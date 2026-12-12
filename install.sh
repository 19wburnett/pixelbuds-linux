#!/bin/sh
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

mkdir -p "$HOME/.local/bin" "$HOME/.config/systemd/user"

cargo build --release --manifest-path "$repo/daemon/Cargo.toml"
install -Dm755 "$repo/daemon/target/release/pixelbuds-wear" "$HOME/.local/bin/pixelbuds-wear"
install -Dm644 "$repo/daemon/pixelbuds-wear.service" "$HOME/.config/systemd/user/pixelbuds-wear.service"

systemctl --user daemon-reload
systemctl --user enable --now pixelbuds-wear.service

echo "Installed daemon: pixelbuds-wear.service"
echo "Bar widget: https://github.com/19wburnett/omarchy-pixelbuds"
echo "  omarchy plugin add https://github.com/19wburnett/omarchy-pixelbuds --enable"
