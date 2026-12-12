//! Pixel Buds wear detection daemon.
//!
//! Keeps a Maestro connection to the Pixel Buds, watches the on-head/off-head
//! event stream, and pauses media when a bud leaves an ear. It also publishes
//! battery and wear state to `$XDG_RUNTIME_DIR/pixelbuds-wear.json` so the
//! Omarchy bar widget can use the same connection instead of polling pbpctrl.

use std::{
    os::unix::fs::PermissionsExt,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    path::PathBuf,
    process::Command,
    str::FromStr,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

use anyhow::{Context, Result, bail};
use bluer::{
    Address, Device, Session,
    rfcomm::{Profile, ProfileHandle, ReqError, Role, Stream},
};
use futures::StreamExt;
use maestro::{
    protocol::{
        codec::Codec,
        types::{
            EartipFitTestResult, HardwareInfo, OobeAction, RuntimeInfo, SoftwareInfo,
            StartEartipFitTestMsg, SubscribeToEartipFitTestResultsMsg,
        },
        utils,
    },
    pwrpc::client::{Client, ClientHandle, ServerStreamRpc, UnaryRpc},
    service::{
        DosimeterService, MaestroService,
        settings::{
            AncState, EqBands, GestureControl, RegularActionTarget, SettingId, SettingValue,
            VolumeAsymmetry,
        },
    },
};
use serde_json::{Value, json};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::{UnixListener, UnixStream},
    sync::{mpsc, oneshot},
};

const DEVICE_NAME: &str = "Pixel Buds Pro 2";
const STATE_NAME: &str = "pixelbuds-wear.json";
const SOCKET_NAME: &str = "pixelbuds-wear.sock";
const COMMAND_TIMEOUT: Duration = Duration::from_secs(3);
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);
const RETRY_DELAY: Duration = Duration::from_secs(2);
const HEARTBEAT: Duration = Duration::from_secs(5);
const PAUSE_DEBOUNCE: Duration = Duration::from_secs(2);
// A new subscription replays the buds' current wear state. That replay is
// the most reliable signal we get (the stream resets often), so act on it.
const SETTLE: Duration = Duration::from_millis(0);
const RESUBSCRIBE_DELAY: Duration = Duration::from_millis(500);
const MAX_STREAM_FAILURES: u32 = 10;

#[derive(Default)]
struct Shared {
    left_in_ear: Option<bool>,
    right_in_ear: Option<bool>,
    left: Option<i32>,
    right: Option<i32>,
    case: Option<i32>,
    left_charging: bool,
    right_charging: bool,
    case_charging: bool,
    left_in_case: bool,
    right_in_case: bool,
    online: bool,
    channel_busy: bool,
    last_pause: Option<Instant>,
    settle_until: Option<Instant>,
    auto_paused: bool,
    mac: String,
    settings: serde_json::Map<String, Value>,
    behavior: serde_json::Map<String, Value>,
    software: Option<Value>,
    hardware: Option<Value>,
    history: Vec<Value>,
    history_last: Option<Instant>,
    wellness: Option<Value>,
    notified_left: bool,
    notified_right: bool,
    notified_case: bool,
}

impl Shared {
    fn new(mac: String) -> Self {
        let mut shared = Self {
            mac,
            behavior: load_behavior(),
            ..Default::default()
        };
        shared.restore();
        shared
    }

    fn restore(&mut self) {
        let Ok(text) = std::fs::read_to_string(self.state_path()) else {
            return;
        };
        let Ok(Value::Object(data)) = serde_json::from_str::<Value>(&text) else {
            return;
        };

        if let Some(Value::Object(settings)) = data.get("settings") {
            self.settings = settings.clone();
        }
        if let Some(value) = data.get("software").filter(|value| !value.is_null()) {
            self.software = Some(value.clone());
        }
        if let Some(value) = data.get("hardware").filter(|value| !value.is_null()) {
            self.hardware = Some(value.clone());
        }
        if let Some(value) = data.get("wellness").filter(|value| !value.is_null()) {
            self.wellness = Some(value.clone());
        }
        if let Some(Value::Array(history)) = data.get("history") {
            self.history = history.clone();
        }
    }

    fn behavior_bool(&self, key: &str, fallback: bool) -> bool {
        self.behavior
            .get(key)
            .and_then(Value::as_bool)
            .unwrap_or(fallback)
    }

    fn save_behavior(&self) {
        let path = config_path();
        let tmp = path.with_extension("json.tmp");
        let mut values = self.behavior.clone();
        values.insert("mac".to_owned(), json!(self.mac));
        let Ok(bytes) = serde_json::to_vec(&Value::Object(values)) else {
            return;
        };
        if std::fs::create_dir_all(config_path().parent().unwrap_or(&path)).is_err() {
            return;
        }
        if std::fs::write(&tmp, bytes).is_ok() {
            let _ = std::fs::rename(&tmp, &path);
        }
    }

    fn state_path(&self) -> PathBuf {
        runtime_dir().join(STATE_NAME)
    }

    fn state_json(&self) -> Value {
        let now = now_ms();

        json!({
            "schema": 1,
            "event": if self.online { "update" } else { "disconnect" },
            "mac": self.mac,
            "device_name": DEVICE_NAME,
            "online": self.online,
            "channel_busy": self.channel_busy,
            "timestamp_ms": now,
            "left": self.left,
            "right": self.right,
            "case": self.case,
            "left_charging": self.left_charging,
            "right_charging": self.right_charging,
            "case_charging": self.case_charging,
            "left_in_case": self.left_in_case,
            "right_in_case": self.right_in_case,
            "left_in_ear": self.left_in_ear,
            "right_in_ear": self.right_in_ear,
            "settings": Value::Object(self.settings.clone()),
            "behavior": Value::Object(self.behavior.clone()),
            "software": self.software,
            "hardware": self.hardware,
            "history": self.history,
            "wellness": self.wellness,
        })
    }

    fn write_state(&self) {
        let path = self.state_path();
        let tmp = path.with_extension("json.tmp");
        let data = self.state_json();

        let Ok(bytes) = serde_json::to_vec(&data) else {
            return;
        };
        if std::fs::create_dir_all(runtime_dir()).is_err() {
            return;
        }
        if std::fs::write(&tmp, bytes).is_ok() {
            let _ = std::fs::rename(&tmp, &path);
        }
    }

    fn merge_wellness(&mut self, key: &str, value: Value) {
        let mut map = match self.wellness.take() {
            Some(Value::Object(map)) => map,
            _ => serde_json::Map::new(),
        };
        map.insert(key.to_owned(), value);
        self.wellness = Some(Value::Object(map));
    }

    fn apply_runtime(&mut self, info: RuntimeInfo) {
        if let Some(placement) = info.placement {
            self.left_in_case = placement.left_bud_in_case;
            self.right_in_case = placement.right_bud_in_case;
        }

        if let Some(battery) = info.battery_info {
            if let Some(case) = battery.case {
                self.case = Some(case.level);
                self.case_charging = case.state == 2;
            }
            if let Some(left) = battery.left {
                if !self.left_in_case {
                    self.left = Some(left.level);
                    self.left_charging = left.state == 2;
                }
            }
            if let Some(right) = battery.right {
                if !self.right_in_case {
                    self.right = Some(right.level);
                    self.right_charging = right.state == 2;
                }
            }
        }

        if self
            .history_last
            .is_none_or(|last| last.elapsed() >= Duration::from_secs(60))
        {
            self.history_last = Some(Instant::now());
            self.history
                .push(json!([now_ms(), self.left, self.right, self.case]));
            if self.history.len() > 120 {
                self.history.remove(0);
            }
        }

        notify_low("Left bud", self.left, &mut self.notified_left);
        notify_low("Right bud", self.right, &mut self.notified_right);
        notify_low("Charging case", self.case, &mut self.notified_case);
    }

    fn apply_action(&mut self, action: OobeAction) {
        // A fresh subscription replays the current state. Ignore the replay
        // for pause/resume decisions, but still record what it says.
        let settled = self
            .settle_until
            .is_none_or(|until| Instant::now() >= until);

        match action {
            OobeAction::LeftOnHead => self.set_in_ear(true, true, settled),
            OobeAction::RightOnHead => self.set_in_ear(false, true, settled),
            OobeAction::LeftOffHead => self.set_in_ear(true, false, settled),
            OobeAction::RightOffHead => self.set_in_ear(false, false, settled),
            _ => return,
        }
        self.write_state();
    }

    fn set_in_ear(&mut self, left: bool, in_ear: bool, settled: bool) {
        let current = if left {
            &mut self.left_in_ear
        } else {
            &mut self.right_in_ear
        };
        let was_in_ear = *current == Some(true);
        *current = Some(in_ear);
        tracing::info!(left, in_ear, was_in_ear, settled, "wear event");

        if !settled {
            return;
        }
        if in_ear {
            if self.auto_paused {
                self.auto_paused = false;
                if self.behavior_bool("resume_on_insert", true) {
                    self.resume_media();
                }
                if self.behavior_bool("mute_on_removal", false) {
                    self.set_mic_muted(false);
                }
            }
        } else if was_in_ear {
            self.auto_paused = true;
            self.pause_media();
            if self.behavior_bool("mute_on_removal", false) {
                self.set_mic_muted(true);
            }
            if self.behavior_bool("lock_on_removal", false) {
                self.lock_screen();
            }
        }
    }

    fn set_mic_muted(&self, muted: bool) {
        let _ = Command::new("wpctl")
            .args([
                "set-mute",
                "@DEFAULT_AUDIO_SOURCE@",
                if muted { "1" } else { "0" },
            ])
            .spawn();
    }

    fn lock_screen(&self) {
        let _ = Command::new("omarchy").args(["system", "lock"]).spawn();
    }

    fn heal_audio(&self) {
        if !self.behavior_bool("heal_audio", false) {
            return;
        }
        let mac = self.mac.replace(':', "_").to_uppercase();
        let Ok(output) = Command::new("pactl").args(["list", "cards", "short"]).output() else {
            return;
        };
        let text = String::from_utf8_lossy(&output.stdout);
        for line in text.lines() {
            if !line.to_uppercase().contains(&mac) {
                continue;
            }
            if let Some(card) = line.split_whitespace().next() {
                let _ = Command::new("pactl")
                    .args(["set-card-profile", card, "a2dp-sink"])
                    .spawn();
                tracing::info!(card, "switched Bluetooth card to A2DP");
            }
            break;
        }
    }

    fn resume_media(&mut self) {
        match Command::new("omarchy-shell")
            .args(["-q", "media", "play"])
            .spawn()
        {
            Ok(_) => tracing::info!("resumed media"),
            Err(error) => tracing::warn!(?error, "failed to resume media"),
        }
    }

    fn pause_media(&mut self) {
        let now = Instant::now();
        if self
            .last_pause
            .is_some_and(|last| now.duration_since(last) < PAUSE_DEBOUNCE)
        {
            return;
        }
        self.last_pause = Some(now);

        match Command::new("omarchy-shell")
            .args(["-q", "media", "pause"])
            .spawn()
        {
            Ok(_) => tracing::info!("paused media"),
            Err(error) => tracing::warn!(?error, "failed to pause media"),
        }
    }
}

#[derive(Clone)]
struct EartipService {
    client: ClientHandle,
    channel_id: u32,
    start: UnaryRpc<StartEartipFitTestMsg, ()>,
    end: UnaryRpc<StartEartipFitTestMsg, ()>,
    subscribe: ServerStreamRpc<SubscribeToEartipFitTestResultsMsg, EartipFitTestResult>,
}

impl EartipService {
    fn new(client: ClientHandle, channel_id: u32) -> Self {
        Self {
            client,
            channel_id,
            start: UnaryRpc::new("maestro_pw.EartipFitTest/StartTest"),
            end: UnaryRpc::new("maestro_pw.EartipFitTest/EndTest"),
            subscribe: ServerStreamRpc::new("maestro_pw.EartipFitTest/SubscribeToResults"),
        }
    }

    async fn run(&mut self) -> Result<Vec<String>> {
        self.start
            .call(&mut self.client, self.channel_id, 0, StartEartipFitTestMsg {})?
            .result()
            .await
            .context("failed to start eartip fit test")?;

        let mut call = self.subscribe.call(
            &mut self.client,
            self.channel_id,
            0,
            SubscribeToEartipFitTestResultsMsg {},
        )?;
        let mut results = Vec::new();
        let deadline = Instant::now() + Duration::from_secs(8);

        loop {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                break;
            }
            match tokio::time::timeout(remaining, call.stream().next()).await {
                Ok(Some(Ok(result))) => results.push(format!("{result:?}")),
                Ok(Some(Err(error))) => {
                    results.push(format!("error: {error}"));
                    break;
                }
                Ok(None) => break,
                Err(_) => break,
            }
        }
        let _ = call.cancel_and_wait().await;

        if let Ok(mut call) =
            self.end
                .call(&mut self.client, self.channel_id, 0, StartEartipFitTestMsg {})
        {
            let _ = call.result().await;
        }
        Ok(results)
    }
}

fn runtime_dir() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

fn socket_path() -> PathBuf {
    runtime_dir().join(SOCKET_NAME)
}

fn config_dir() -> PathBuf {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|home| PathBuf::from(home).join(".config")))
        .unwrap_or_else(|| PathBuf::from("/tmp"));
    base.join("pixelbuds-wear")
}

fn config_path() -> PathBuf {
    config_dir().join("config.json")
}

fn legacy_config_path() -> PathBuf {
    config_dir().join("behavior.json")
}

fn read_config_text() -> Option<String> {
    std::fs::read_to_string(config_path())
        .ok()
        .or_else(|| std::fs::read_to_string(legacy_config_path()).ok())
}

fn configured_mac() -> Option<String> {
    let text = read_config_text()?;
    let value: Value = serde_json::from_str(&text).ok()?;
    value
        .get("mac")
        .and_then(Value::as_str)
        .filter(|mac| !mac.is_empty())
        .map(str::to_owned)
}

fn load_behavior() -> serde_json::Map<String, Value> {
    let mut behavior = serde_json::Map::new();
    behavior.insert("resume_on_insert".to_owned(), json!(true));
    behavior.insert("mute_on_removal".to_owned(), json!(false));
    behavior.insert("lock_on_removal".to_owned(), json!(false));
    behavior.insert("heal_audio".to_owned(), json!(false));

    if let Some(text) = read_config_text() {
        if let Ok(Value::Object(saved)) = serde_json::from_str::<Value>(&text) {
            for (key, value) in saved {
                if behavior.contains_key(&key) || key == "mac" {
                    behavior.insert(key, value);
                }
            }
        }
    }
    behavior
}

fn notify_low(name: &str, level: Option<i32>, notified: &mut bool) {
    let Some(level) = level else {
        return;
    };
    if level <= 15 && !*notified {
        *notified = true;
        let _ = Command::new("notify-send")
            .args([
                "-a",
                "Pixel Buds",
                "Pixel Buds",
                &format!("{name} is at {level}%"),
            ])
            .spawn();
    } else if level > 20 {
        *notified = false;
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

struct BrokerRequest {
    name: String,
    value: Option<Value>,
    reply: oneshot::Sender<Value>,
}

async fn socket_server(tx: mpsc::Sender<BrokerRequest>, connected: Arc<AtomicBool>) {
    let path = socket_path();
    let _ = std::fs::remove_file(&path);

    let listener = match UnixListener::bind(&path) {
        Ok(listener) => listener,
        Err(error) => {
            tracing::error!(?error, "failed to bind command socket");
            return;
        }
    };
    let _ = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600));

    loop {
        match listener.accept().await {
            Ok((stream, _)) => {
                let tx = tx.clone();
                let connected = connected.clone();
                tokio::spawn(async move {
                    if let Err(error) = handle_client(stream, tx, connected).await {
                        tracing::warn!(?error, "command client failed");
                    }
                });
            }
            Err(error) => {
                tracing::warn!(?error, "command socket accept failed");
                tokio::time::sleep(Duration::from_secs(1)).await;
            }
        }
    }
}

async fn handle_client(
    stream: UnixStream,
    tx: mpsc::Sender<BrokerRequest>,
    connected: Arc<AtomicBool>,
) -> Result<()> {
    let (reader, mut writer) = stream.into_split();
    let mut lines = BufReader::new(reader).lines();

    while let Some(line) = lines.next_line().await? {
        let response = if !connected.load(Ordering::Relaxed) {
            json!({"ok": false, "error": "Pixel Buds not connected"})
        } else { match serde_json::from_str::<Value>(&line) {
            Ok(request) => {
                let name = request.get("setting").and_then(Value::as_str).unwrap_or("").to_string();
                let value = request.get("value").cloned();
                let (reply, answer) = oneshot::channel();

                match tx.send(BrokerRequest { name, value, reply }).await {
                    Ok(()) => match tokio::time::timeout(COMMAND_TIMEOUT, answer).await {
                        Ok(Ok(response)) => response,
                        Ok(Err(_)) => json!({"ok": false, "error": "daemon dropped the request"}),
                        Err(_) => json!({"ok": false, "error": "timed out"}),
                    },
                    Err(_) => json!({"ok": false, "error": "Pixel Buds not connected"}),
                }
            }
            Err(error) => json!({"ok": false, "error": format!("invalid JSON: {error}")}),
        } };

        writer.write_all(serde_json::to_string(&response)?.as_bytes()).await?;
        writer.write_all(b"\n").await?;
    }

    Ok(())
}

fn setting_id(name: &str) -> Result<SettingId> {
    Ok(match name {
        "anc" => SettingId::CurrentAncrState,
        "eq" => SettingId::CurrentUserEq,
        "balance" => SettingId::VolumeAsymmetry,
        "mono" => SettingId::SumToMono,
        "multipoint" => SettingId::MultipointEnable,
        "ohd" => SettingId::OhdEnable,
        "speech_detection" => SettingId::SpeechDetection,
        "volume_eq" => SettingId::VolumeEqEnable,
        "volume_exposure" => SettingId::VolumeExposureNotifications,
        "gestures" => SettingId::GestureEnable,
        "gesture_control" => SettingId::GestureControl,
        "auto_ota" => SettingId::AutoOtaEnable,
        other => bail!("unknown setting: {other}"),
    })
}

fn parse_anc(value: &str) -> AncState {
    match value {
        "off" => AncState::Off,
        "active" => AncState::Active,
        "aware" => AncState::Aware,
        "adaptive" => AncState::Adaptive,
        _ => AncState::Unknown(-1),
    }
}

fn parse_target(value: &str) -> RegularActionTarget {
    match value {
        "check-notifications" => RegularActionTarget::CheckNotifications,
        "previous" => RegularActionTarget::PreviousTrackRepeat,
        "next" => RegularActionTarget::NextTrack,
        "play-pause" => RegularActionTarget::PlayPauseTrack,
        "anc" => RegularActionTarget::AncControl,
        "assistant" => RegularActionTarget::AssistantQuery,
        _ => RegularActionTarget::Unknown(-1),
    }
}

fn setting_value(name: &str, value: Value) -> Result<SettingValue> {
    let boolean = || value.as_bool().context("expected a boolean");
    Ok(match name {
        "anc" => SettingValue::CurrentAncrState(parse_anc(value.as_str().unwrap_or(""))),
        "eq" => {
            let bands = value.as_array().context("expected five EQ bands")?;
            if bands.len() != 5 {
                bail!("expected five EQ bands");
            }
            let band = |index: usize| bands[index].as_f64().unwrap_or(0.0) as f32;
            SettingValue::CurrentUserEq(EqBands::new(
                band(0), band(1), band(2), band(3), band(4),
            ))
        }
        "balance" => SettingValue::VolumeAsymmetry(VolumeAsymmetry::from_normalized(
            value.as_i64().unwrap_or(0) as i32,
        )),
        "mono" => SettingValue::SumToMono(boolean()?),
        "multipoint" => SettingValue::MultipointEnable(boolean()?),
        "ohd" => SettingValue::OhdEnable(boolean()?),
        "speech_detection" => SettingValue::SpeechDetection(boolean()?),
        "volume_eq" => SettingValue::VolumeEqEnable(boolean()?),
        "volume_exposure" => SettingValue::VolumeExposureNotifications(boolean()?),
        "gestures" => SettingValue::GestureEnable(boolean()?),
        "auto_ota" => SettingValue::AutoOtaEnable(boolean()?),
        "gesture_control" => {
            let left = parse_target(value.get("left").and_then(Value::as_str).unwrap_or(""));
            let right = parse_target(value.get("right").and_then(Value::as_str).unwrap_or(""));
            SettingValue::GestureControl(GestureControl { left, right })
        }
        other => bail!("unknown setting: {other}"),
    })
}

fn setting_to_json(value: &SettingValue) -> (&'static str, Value) {
    match value {
        SettingValue::CurrentAncrState(x) => ("anc", json!(x.as_str())),
        SettingValue::CurrentUserEq(x) => (
            "eq",
            json!([
                x.low_bass(),
                x.bass(),
                x.mid(),
                x.treble(),
                x.upper_treble()
            ]),
        ),
        SettingValue::VolumeAsymmetry(x) => ("balance", json!(x.value())),
        SettingValue::SumToMono(x) => ("mono", json!(x)),
        SettingValue::MultipointEnable(x) => ("multipoint", json!(x)),
        SettingValue::OhdEnable(x) => ("ohd", json!(x)),
        SettingValue::SpeechDetection(x) => ("speech_detection", json!(x)),
        SettingValue::VolumeEqEnable(x) => ("volume_eq", json!(x)),
        SettingValue::VolumeExposureNotifications(x) => ("volume_exposure", json!(x)),
        SettingValue::GestureEnable(x) => ("gestures", json!(x)),
        SettingValue::GestureControl(x) => (
            "gesture_control",
            json!({"left": x.left.as_str(), "right": x.right.as_str()}),
        ),
        SettingValue::AutoOtaEnable(x) => ("auto_ota", json!(x)),
        other => ("unknown", json!(format!("{other:?}"))),
    }
}

fn software_json(info: SoftwareInfo) -> Value {
    let mut case = String::new();
    let mut left = String::new();
    let mut right = String::new();

    if let Some(firmware) = info.firmware {
        if let Some(version) = firmware.case {
            case = version.version_string;
        }
        if let Some(version) = firmware.left {
            left = version.version_string;
        }
        if let Some(version) = firmware.right {
            right = version.version_string;
        }
    }

    json!({"case": case, "left": left, "right": right})
}

fn hardware_json(info: HardwareInfo) -> Value {
    let mut case = String::new();
    let mut left = String::new();
    let mut right = String::new();

    if let Some(serials) = info.serial_number {
        case = serials.case;
        left = serials.left;
        right = serials.right;
    }

    json!({"case": case, "left": left, "right": right})
}

async fn refresh_device_info(service: &mut MaestroService, shared: &mut Shared) {
    if let Ok(Ok(info)) = tokio::time::timeout(COMMAND_TIMEOUT, service.get_software_info()).await {
        shared.software = Some(software_json(info));
    }
    if let Ok(Ok(info)) = tokio::time::timeout(COMMAND_TIMEOUT, service.get_hardware_info()).await {
        shared.hardware = Some(hardware_json(info));
    }
    shared.write_state();
}

async fn measure_wellness(dosimeter: &mut DosimeterService) -> Result<Value> {
    let mut db = None;
    let mut call = dosimeter
        .subscribe_to_live_db()
        .context("live level subscribe failed")?;
    let reading = tokio::time::timeout(Duration::from_secs(4), async {
        call.stream().next().await
    })
    .await;
    if let Ok(Some(Ok(message))) = reading {
        if message.intensity > 0.0 {
            let value = (message.intensity.log10() * 10.0) as f64;
            db = Some((value * 10.0).round() / 10.0);
        }
    }
    let _ = call.cancel_and_wait().await;

    Ok(json!({"db": db}))
}

async fn handle_command(
    service: &mut MaestroService,
    dosimeter: &mut DosimeterService,
    eartip: &mut EartipService,
    shared: &mut Shared,
    name: String,
    value: Option<Value>,
) -> Value {
    if name.is_empty() {
        return json!({"ok": true, "state": shared.state_json()});
    }

    if name == "dosimeter" {
        return match measure_wellness(dosimeter).await {
            Ok(wellness) => {
                let db = wellness.get("db").cloned().unwrap_or(Value::Null);
                shared.merge_wellness("db", db);
                shared.write_state();
                json!({"ok": true, "wellness": wellness})
            }
            Err(error) => json!({"ok": false, "error": error.to_string()}),
        };
    }

    if name == "eartip" {
        return match eartip.run().await {
            Ok(results) => {
                shared.merge_wellness("eartip", json!(results));
                shared.write_state();
                json!({"ok": true, "results": results})
            }
            Err(error) => json!({"ok": false, "error": error.to_string()}),
        };
    }

    if matches!(
        name.as_str(),
        "resume_on_insert" | "mute_on_removal" | "lock_on_removal" | "heal_audio"
    ) {
        if let Some(value) = value {
            shared.behavior.insert(name.clone(), value);
            shared.save_behavior();
        }
        let current = shared.behavior.get(&name).cloned().unwrap_or(json!(false));
        shared.write_state();
        return json!({"ok": true, "setting": name, "value": current});
    }

    let result = async {
        let id = setting_id(&name)?;
        if let Some(value) = value {
            let setting = setting_value(&name, value)?;
            tokio::time::timeout(COMMAND_TIMEOUT, service.write_setting(setting))
                .await
                .context("write timed out")??;
        }
        let setting = tokio::time::timeout(COMMAND_TIMEOUT, service.read_setting_var(id))
            .await
            .context("read timed out")??;
        let (name, value) = setting_to_json(&setting);
        shared.settings.insert(name.to_string(), value.clone());
        shared.write_state();
        Ok::<Value, anyhow::Error>(json!({"ok": true, "setting": name, "value": value}))
    }
    .await;

    match result {
        Ok(response) => response,
        Err(error) => json!({"ok": false, "error": error.to_string()}),
    }
}

async fn bud_address(session: &Session) -> Result<Address> {
    if let Ok(value) = std::env::var("PIXELBUDS_MAC") {
        return Address::from_str(&value)
            .with_context(|| format!("invalid Pixel Buds address: {value}"));
    }
    if let Some(value) = configured_mac() {
        return Address::from_str(&value)
            .with_context(|| format!("invalid Pixel Buds address: {value}"));
    }

    let adapter = session
        .default_adapter()
        .await
        .context("no Bluetooth adapter available")?;
    for address in adapter.device_addresses().await? {
        let device = adapter.device(address)?;
        if !device.is_paired().await.unwrap_or(false) {
            continue;
        }
        let alias = device.alias().await.unwrap_or_default();
        if alias.to_lowercase().contains("pixel buds") {
            tracing::info!(%address, "discovered Pixel Buds");
            return Ok(address);
        }
    }

    bail!("no Pixel Buds found; set \"mac\" in ~/.config/pixelbuds-wear/config.json")
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<()> {
    tracing_subscriber::fmt().with_target(false).init();

    let session = Session::new().await.context("failed to open Bluetooth session")?;
    let address = bud_address(&session).await?;
    let adapter = session
        .default_adapter()
        .await
        .context("no Bluetooth adapter available")?;
    let device = adapter.device(address)?;

    let mut shared = Shared::new(address.to_string());
    shared.write_state();

    let (command_tx, mut command_rx) = mpsc::channel(8);
    let connected = Arc::new(AtomicBool::new(false));
    tokio::spawn(socket_server(command_tx, connected.clone()));

    let profile = Profile {
        uuid: maestro::UUID,
        role: Some(Role::Client),
        require_authentication: Some(false),
        require_authorization: Some(false),
        auto_connect: Some(false),
        ..Default::default()
    };
    let mut profile = session
        .register_profile(profile)
        .await
        .context("failed to register Maestro profile")?;

    loop {
        tracing::info!("connecting to {}", address);
        match run_connection(&device, &mut shared, &mut profile, &mut command_rx, &connected).await {
            Ok(()) => tracing::info!("connection ended"),
            Err(error) => tracing::warn!(?error, "connection failed"),
        }

        connected.store(false, Ordering::Relaxed);
        shared.online = false;
        shared.channel_busy = false;
        shared.write_state();
        tokio::time::sleep(RETRY_DELAY).await;
    }
}

async fn run_connection(
    device: &Device,
    shared: &mut Shared,
    profile: &mut ProfileHandle,
    commands: &mut mpsc::Receiver<BrokerRequest>,
    connected: &AtomicBool,
) -> Result<()> {
    let stream = connect_maestro_rfcomm(device, profile, shared).await?;
    let stream = Codec::new().wrap(stream);

    let mut client = Client::new(stream);
    let handle = client.handle();
    let channel = utils::resolve_channel(&mut client)
        .await
        .context("failed to resolve Maestro channel")?;

    let mut dosimeter = DosimeterService::new(handle.clone(), channel);
    let mut eartip = EartipService::new(handle.clone(), channel);
    let mut service = MaestroService::new(handle, channel);

    shared.online = true;
    shared.write_state();
    connected.store(true, Ordering::Relaxed);
    shared.heal_audio();
    tracing::info!("connected; listening for wear events");

    // The client task drives all Maestro I/O. Keeping it separate means a
    // command RPC can wait for its reply without starving the connection.
    let mut client_task = tokio::spawn(async move { client.run().await });
    refresh_device_info(&mut service, shared).await;
    let mut heartbeat = tokio::time::interval(HEARTBEAT);
    let mut failures = 0u32;

    'resubscribe: loop {
        let mut runtime = service
            .subscribe_to_runtime_info()
            .context("failed to subscribe to runtime info")?;
        let mut actions = service
            .subscribe_to_oobe_actions()
            .context("failed to subscribe to wear events")?;

        // A new subscription replays the current wear state; don't act on it.
        shared.settle_until = Some(Instant::now() + SETTLE);

        let runtime_stream = runtime.stream();
        let action_stream = actions.stream();
        tokio::pin!(runtime_stream, action_stream);

        loop {
            tokio::select! {
                result = &mut client_task => {
                    match result {
                        Ok(Ok(())) => bail!("Maestro client ended"),
                        Ok(Err(error)) => return Err(error).context("Maestro client failed"),
                        Err(error) => return Err(error).context("Maestro client task failed"),
                    }
                }
                message = runtime_stream.next() => {
                    match message {
                        Some(Ok(info)) => {
                            failures = 0;
                            shared.apply_runtime(info);
                            shared.write_state();
                        }
                        Some(Err(error)) => return Err(error).context("runtime stream failed"),
                        None => {
                            failures += 1;
                            tracing::warn!("runtime stream ended; resubscribing");
                            if failures > MAX_STREAM_FAILURES {
                                bail!("runtime stream keeps ending");
                            }
                            tokio::time::sleep(RESUBSCRIBE_DELAY).await;
                            continue 'resubscribe;
                        }
                    }
                }
                message = action_stream.next() => {
                    match message {
                        Some(Ok(response)) => {
                            failures = 0;
                            let action = OobeAction::try_from(response.action).unwrap_or(OobeAction::Unknown);
                            shared.apply_action(action);
                        }
                        Some(Err(error)) => return Err(error).context("wear stream failed"),
                        None => {
                            failures += 1;
                            tracing::warn!("wear stream ended; resubscribing");
                            if failures > MAX_STREAM_FAILURES {
                                bail!("wear stream keeps ending");
                            }
                            tokio::time::sleep(RESUBSCRIBE_DELAY).await;
                            continue 'resubscribe;
                        }
                    }
                }
                command = commands.recv() => {
                    if let Some(BrokerRequest { name, value, reply }) = command {
                        let response = handle_command(&mut service, &mut dosimeter, &mut eartip, shared, name, value).await;
                        let _ = reply.send(response);
                    }
                }
                _ = heartbeat.tick() => shared.write_state(),
            }
        }
    }
}

async fn connect_maestro_rfcomm(
    device: &Device,
    profile: &mut ProfileHandle,
    shared: &mut Shared,
) -> Result<Stream> {
    let connect = connect_profile(device, shared);
    let accept = accept_profile(profile, device.address());

    let (_, stream) = tokio::try_join!(connect, accept)?;
    Ok(stream)
}

async fn connect_profile(device: &Device, shared: &mut Shared) -> Result<()> {
    loop {
        match tokio::time::timeout(CONNECT_TIMEOUT, device.connect_profile(&maestro::UUID)).await {
            Ok(Ok(())) => {
                shared.channel_busy = false;
                shared.write_state();
                return Ok(());
            }
            Ok(Err(error)) => {
                let debug = format!("{error:?}").to_lowercase();
                shared.channel_busy = debug.contains("busy")
                    || debug.contains("inprogress")
                    || debug.contains("in progress")
                    || debug.contains("resource");
                shared.write_state();
                tracing::warn!(?error, "Maestro profile connect failed; retrying");
            }
            Err(_) => {
                // A pending connect usually means another host (the phone)
                // holds the single Maestro RFCOMM channel.
                shared.channel_busy = true;
                shared.write_state();
                tracing::warn!("Maestro profile connect timed out; retrying");
            }
        }
        tokio::time::sleep(RETRY_DELAY).await;
    }
}

async fn accept_profile(handle: &mut ProfileHandle, address: Address) -> Result<Stream> {
    while let Some(request) = handle.next().await {
        if request.device() == address {
            return request.accept().context("failed to accept Maestro connection");
        }
        request.reject(ReqError::Rejected);
    }
    bail!("Maestro profile terminated without a connection request")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn anc_names_round_trip() {
        for name in ["off", "active", "aware", "adaptive"] {
            assert_eq!(parse_anc(name).as_str(), name);
        }
    }

    #[test]
    fn eq_setting_round_trips() {
        let setting = setting_value("eq", json!([-1.0, 0.5, 1.0, 2.5, 6.0])).unwrap();
        let (name, value) = setting_to_json(&setting);
        assert_eq!(name, "eq");
        assert_eq!(value, json!([-1.0, 0.5, 1.0, 2.5, 6.0]));
    }

    #[test]
    fn boolean_setting_round_trips() {
        let setting = setting_value("multipoint", json!(true)).unwrap();
        let (name, value) = setting_to_json(&setting);
        assert_eq!(name, "multipoint");
        assert_eq!(value, json!(true));
    }

    #[test]
    fn gesture_setting_round_trips() {
        let setting =
            setting_value("gesture_control", json!({"left": "anc", "right": "assistant"}))
                .unwrap();
        let (name, value) = setting_to_json(&setting);
        assert_eq!(name, "gesture_control");
        assert_eq!(value, json!({"left": "anc", "right": "assistant"}));
    }

    #[test]
    fn unknown_setting_is_rejected() {
        assert!(setting_value("nope", json!(1)).is_err());
        assert!(setting_id("nope").is_err());
    }
}
