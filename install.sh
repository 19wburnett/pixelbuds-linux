#!/bin/sh
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

mkdir -p "$HOME/.config/omarchy/plugins" "$HOME/.local/bin" "$HOME/.config/systemd/user"
destination="$HOME/.config/omarchy/plugins/weston.pixelbuds"
if [ -e "$destination" ] && [ ! -L "$destination" ]; then
  echo "$destination already exists and is not a symlink; refusing to replace it" >&2
  exit 1
fi
ln -sfn "$repo/plugin" "$destination"

cargo build --release --manifest-path "$repo/daemon/Cargo.toml"
install -Dm755 "$repo/daemon/target/release/pixelbuds-wear" "$HOME/.local/bin/pixelbuds-wear"
install -Dm644 "$repo/daemon/pixelbuds-wear.service" "$HOME/.config/systemd/user/pixelbuds-wear.service"

systemctl --user daemon-reload
systemctl --user enable --now pixelbuds-wear.service

echo "Installed. Plugin: $HOME/.config/omarchy/plugins/weston.pixelbuds"
echo "Service: pixelbuds-wear.service"
