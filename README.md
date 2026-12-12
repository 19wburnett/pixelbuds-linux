# pixelbuds-linux

Linux tooling for Google Pixel Buds Pro 2 on Omarchy: an Omarchy bar widget
and a small daemon that reads the buds' Maestro protocol connection.

## Layout

- `plugin/` - `weston.pixelbuds`, the Omarchy bar widget (battery, case and
  wear state for the bar and popup).
- `daemon/` - `pixelbuds-wear`, the Rust daemon that keeps the single Maestro
  connection open, pauses/resumes media on in-ear/off-ear events, and
  publishes battery/placement/wear state for the widget.

The plugin is installed at
`~/.config/omarchy/plugins/weston.pixelbuds` (a symlink to `plugin/` here).
The daemon binary is installed at `~/.local/bin/pixelbuds-wear` and runs as
the `pixelbuds-wear.service` systemd user unit.

## Features

- Wear detection: pause on bud removal, resume on reinsertion.
- Battery, charging, case placement, last-seen case state and history graph.
- Device info: firmware versions and serial numbers.
- Sound controls: ANC mode, 5-band EQ, balance, mono, volume EQ.
- Controls: multipoint, in-ear detection, speech detection, volume alerts,
  gestures and per-bud hold action.
- Wellness: live dB reading and eartip fit test.
- Persisted behaviors: resume on insert, mute mic / lock screen on removal,
  switch to A2DP on connect.

An AUR-style PKGBUILD lives in `packaging/`.

## Control socket

The daemon also listens on `$XDG_RUNTIME_DIR/pixelbuds-wear.sock` so the
widget can change settings over the same Maestro connection. Requests are one
JSON object per line:

```sh
plugin/pbctl.py '{"setting": "anc"}'                    # read
plugin/pbctl.py '{"setting": "anc", "value": "aware"}'  # write
plugin/pbctl.py '{}'                                    # state snapshot
```

Supported settings: `anc`, `eq`, `balance`, `mono`, `multipoint`, `ohd`,
`speech_detection`, `volume_eq`, `volume_exposure`, `gestures`,
`gesture_control`, `auto_ota`.

## Install

For development, from a checkout:

```sh
./install.sh
```

Rebuild and reinstall after changing the daemon with the same script.

For a release install, add the widget through Omarchy's git-based plugin
installer (`omarchy plugin add <git-url>`) and install the daemon from the
AUR package or build it with `cargo build --release --manifest-path
daemon/Cargo.toml`.

## Configuration

The daemon picks a paired Bluetooth device whose name contains "Pixel Buds".
To pin a specific device, set its address in
`~/.config/pixelbuds-wear/config.json`:

```json
{"mac": "AA:BB:CC:DD:EE:FF"}
```

`PIXELBUDS_MAC` overrides the file. The widget saves its behavior toggles
(resume on insert, mute/lock on removal, A2DP healing) in the same file.

## Hardware notes

- The case has no Bluetooth radio. Its level and charging state are only
  visible while at least one bud is inside it; otherwise the widget shows the
  last known value as `Last seen`.
- In-ear wear comes from the buds' on-head detection over Maestro
  (`SubscribeToOobeActions`). The Maestro channel accepts one client, so a
  phone's Pixel Buds service can temporarily hold it; the daemon retries.
