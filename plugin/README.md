# weston.pixelbuds

Omarchy bar widget showing left bud, right bud and charging case battery for
Google Pixel Buds Pro 2. Click the bar readout for a detailed popup.

## Data sources

On the Pixel Buds Pro 2 the **case battery is not** in the Fast Pair battery
message that `pbwatch` reads — that message's case byte is always `0xff`
("unknown"). The phone reads the case from a separate RFCOMM channel, the
Maestro `SubscribeRuntimeInfo` stream. `pbpctrl` speaks that protocol.

- Primary: `/home/user/.local/bin/pbpctrl --device AA:BB:CC:DD:EE:FF show battery`
  (built from git with `cargo update -p bluer`; the AUR package fails to build on
  Rust 1.100 because of its pinned old `bluer`).
- Fallback: `pbwatch` state file at `$XDG_RUNTIME_DIR/pbwatch/state-<mac>.json`
  for left/right when `pbpctrl` is unavailable. Its service lives at
  `~/.config/systemd/user/pbwatch.service` and runs with `--no-notify`.

`battery.py` merges these, validates the values and prints a small JSON object.
The QML widget polls it every 5 seconds.

## Pausing media when the buds leave your ears

The buds do expose in-ear wear over the Maestro protocol: its OOBE action
stream reports `LEFT_ON_HEAD`, `LEFT_OFF_HEAD`, `RIGHT_ON_HEAD` and
`RIGHT_OFF_HEAD` (on-head detection is the buds' `ohd` setting).

The `pixelbuds-wear` daemon (source in `~/Projects/pixelbuds-linux/daemon`) keeps the
Maestro connection open, calls `omarchy-shell media pause` when a bud leaves
an ear, and publishes battery/placement/wear state to
`$XDG_RUNTIME_DIR/pixelbuds-wear.json`. `battery.py` reads that file first, so
the widget and the daemon share one connection instead of polling pbpctrl.
The daemon is managed by `pixelbuds-wear.service`.

The Maestro channel accepts one client at a time. If a phone's Pixel Buds
service holds it, the daemon keeps retrying and wear pausing resumes when the
channel frees up.

The popup also exposes the Maestro settings the phone app has: ANC mode,
5-band EQ, balance, mono, volume EQ, multipoint, in-ear detection, speech
detection, volume alerts, gestures, and the hold action for each bud. Controls
go through `pbctl.py` to the daemon's `pixelbuds-wear.sock`.

The widget also pauses on Bluetooth disconnect (buds put in the case, powered
off, or out of range), using the shell's `Quickshell.Bluetooth` and
`Quickshell.Services.Mpris` services. Two properties can be overridden in the
`weston.pixelbuds` entry in `~/.config/omarchy/shell.json`:

- `budAddress` (default `AA:BB:CC:DD:EE:FF`) - which Bluetooth device to watch
- `pauseOnDisconnect` (default `true`) - set to `false` to turn disconnect pausing off

## Notes

- The case has no Bluetooth radio. Its level and charging state are only
  reported when **at least one bud is inside the case** (and the lid is open).
  With both buds out, the phone app also shows no case level. The widget keeps
  the last known case level and labels it `Last seen`; the charging bolt is
  only shown while a bud is in the case (a stale "charging" would lie).
- A bud inside the case is reported as "unknown" by the buds. Like the phone
  app, `battery.py` keeps its last seen level in
  `$XDG_RUNTIME_DIR/pixelbuds-last.json` and shows it with an `In case` marker.
  The cache clears on logout/reboot.
- To hide the widget: `omarchy plugin disable weston.pixelbuds`.
- To stop the fallback monitor: `systemctl --user disable --now pbwatch`.
