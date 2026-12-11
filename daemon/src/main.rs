//! Pixel Buds wear detection daemon.
//!
//! Keeps a Maestro connection to the Pixel Buds, watches the on-head/off-head
//! event stream, and pauses media when a bud leaves an ear. It also publishes
//! battery and wear state to `$XDG_RUNTIME_DIR/pixelbuds-wear.json` so the
//! Omarchy bar widget can use the same connection instead of polling pbpctrl.

use std::{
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
        types::{OobeAction, RuntimeInfo},
        utils,
    },
    pwrpc::client::Client,
    service::MaestroService,
};
use serde_json::json;

const DEFAULT_MAC: &str = "AA:BB:CC:DD:EE:FF";
const DEVICE_NAME: &str = "Pixel Buds Pro 2";
const STATE_NAME: &str = "pixelbuds-wear.json";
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
    last_pause: Option<Instant>,
    settle_until: Option<Instant>,
    auto_paused: bool,
    mac: String,
}

impl Shared {
    fn new(mac: String) -> Self {
        Self {
            mac,
            ..Default::default()
        }
    }

    fn state_path(&self) -> PathBuf {
        runtime_dir().join(STATE_NAME)
    }

    fn write_state(&self) {
        let path = self.state_path();
        let tmp = path.with_extension("json.tmp");
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0);

        let data = json!({
            "schema": 1,
            "event": if self.online { "update" } else { "disconnect" },
            "mac": self.mac,
            "device_name": DEVICE_NAME,
            "online": self.online,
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
        });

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
                self.resume_media();
            }
        } else if was_in_ear {
            self.auto_paused = true;
            self.pause_media();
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

fn runtime_dir() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

fn bud_address() -> Result<Address> {
    let value = std::env::var("PIXELBUDS_MAC").unwrap_or_else(|_| DEFAULT_MAC.to_owned());
    Address::from_str(&value).with_context(|| format!("invalid Pixel Buds address: {value}"))
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<()> {
    tracing_subscriber::fmt().with_target(false).init();

    let address = bud_address()?;
    let session = Session::new().await.context("failed to open Bluetooth session")?;
    let adapter = session
        .default_adapter()
        .await
        .context("no Bluetooth adapter available")?;
    let device = adapter.device(address)?;

    let mut shared = Shared::new(address.to_string());
    shared.write_state();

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
        match run_connection(&device, &mut shared, &mut profile).await {
            Ok(()) => tracing::info!("connection ended"),
            Err(error) => tracing::warn!(?error, "connection failed"),
        }

        shared.online = false;
        shared.write_state();
        tokio::time::sleep(RETRY_DELAY).await;
    }
}

async fn run_connection(
    device: &Device,
    shared: &mut Shared,
    profile: &mut ProfileHandle,
) -> Result<()> {
    let stream = connect_maestro_rfcomm(device, profile).await?;
    let stream = Codec::new().wrap(stream);

    let mut client = Client::new(stream);
    let handle = client.handle();
    let channel = utils::resolve_channel(&mut client)
        .await
        .context("failed to resolve Maestro channel")?;

    let mut service = MaestroService::new(handle, channel);

    shared.online = true;
    shared.write_state();
    tracing::info!("connected; listening for wear events");

    let run = client.run();
    tokio::pin!(run);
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
                result = &mut run => {
                    result.context("Maestro client failed")?;
                    bail!("Maestro client ended");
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
                _ = heartbeat.tick() => shared.write_state(),
            }
        }
    }
}

async fn connect_maestro_rfcomm(device: &Device, profile: &mut ProfileHandle) -> Result<Stream> {
    let connect = connect_profile(device);
    let accept = accept_profile(profile, device.address());

    let (_, stream) = tokio::try_join!(connect, accept)?;
    Ok(stream)
}

async fn connect_profile(device: &Device) -> Result<()> {
    loop {
        match tokio::time::timeout(CONNECT_TIMEOUT, device.connect_profile(&maestro::UUID)).await {
            Ok(Ok(())) => return Ok(()),
            Ok(Err(error)) => tracing::warn!(?error, "Maestro profile connect failed; retrying"),
            Err(_) => tracing::warn!("Maestro profile connect timed out; retrying"),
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
