# pixelbuds-linux

Linux daemon for Google Pixel Buds Pro 2. It keeps a Maestro-protocol
connection to the buds, detects in-ear wear, pauses/resumes media, and brokers
the buds' settings for the Omarchy bar widget.

The bar widget lives in its own marketplace-ready repository:
[19wburnett/omarchy-pixelbuds](https://github.com/19wburnett/omarchy-pixelbuds).

## Layout

- `daemon/` - `pixelbuds-wear`, the Rust daemon. It owns the single Maestro
  connection, publishes state to `$XDG_RUNTIME_DIR/pixelbuds-wear.json`, and
  listens on `$XDG_RUNTIME_DIR/pixelbuds-wear.sock`.
- `packaging/` - AUR-style PKGBUILD for the daemon.

The daemon binary installs to `~/.local/bin/pixelbuds-wear` and runs as the
`pixelbuds-wear.service` systemd user unit.

## What the daemon does

- Pauses media when a bud leaves an ear and resumes when it goes back in.
- Publishes battery, charging, case placement, in-ear state, firmware/serial
  info, battery history and wellness readings.
- Reads and writes ANC, 5-band EQ, balance, mono, volume EQ, multipoint,
  in-ear detection, speech detection, volume alerts, gestures and hold action.
- Runs a live-dB wellness reading and the eartip fit test.
- Optional behaviors: mute mic / lock screen on removal, switch to A2DP on
  connect.

## Control socket

Requests are one JSON object per line:

```sh
printf '%s\n' '{"setting": "anc"}' | socat - UNIX-CONNECT:"$XDG_RUNTIME_DIR/pixelbuds-wear.sock"
printf '%s\n' '{"setting": "anc", "value": "aware"}' | socat - UNIX-CONNECT:"$XDG_RUNTIME_DIR/pixelbuds-wear.sock"
printf '%s\n' '{}' | socat - UNIX-CONNECT:"$XDG_RUNTIME_DIR/pixelbuds-wear.sock"
```

The widget ships a small `pbctl.py` client. Supported settings: `anc`, `eq`,
`balance`, `mono`, `multipoint`, `ohd`, `speech_detection`, `volume_eq`,
`volume_exposure`, `gestures`, `gesture_control`, `auto_ota`, plus the
behavior keys `resume_on_insert`, `mute_on_removal`, `lock_on_removal` and
`heal_audio`.

## Install

From a checkout:

```sh
./install.sh
```

Or build and install manually:

```sh
cargo build --release --manifest-path daemon/Cargo.toml
install -Dm755 daemon/target/release/pixelbuds-wear ~/.local/bin/pixelbuds-wear
install -Dm644 daemon/pixelbuds-wear.service ~/.config/systemd/user/
systemctl --user enable --now pixelbuds-wear.service
```

Install the bar widget separately:

```sh
omarchy plugin add https://github.com/19wburnett/omarchy-pixelbuds --enable
```

## Configuration

The daemon picks a paired Bluetooth device whose name contains "Pixel Buds".
To pin a specific device, put its address in
`~/.config/pixelbuds-wear/config.json`:

```json
{"mac": "AA:BB:CC:DD:EE:FF"}
```

`PIXELBUDS_MAC` overrides the file.

## Hardware notes

- The case has no Bluetooth radio. Its level and charging state are only
  visible while at least one bud is inside it.
- In-ear wear comes from the buds' on-head detection over Maestro
  (`SubscribeToOobeActions`).
- The Maestro channel accepts one client. If a phone's Pixel Buds service
  holds it, the daemon retries and reports the busy state; disconnect the buds
  on the phone (Bluetooth can stay on) to free it.

## License

MIT
