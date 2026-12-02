#!/bin/bash 

# Always run as sudo
if [[ $EUID -ne 0 ]]; then
  exec sudo bash "$(realpath "${BASH_SOURCE[0]}")" "$@"
fi

# Create fonts dir
mkdir -p "$HOME/.local/share/fonts/"

CURRENT_DIR="${CURRENT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/arch" && pwd)}"

# Downloads

dnf copr enable imput/helium 
dnf copr enable lionheartp/Hyprland fedora-44-aarch64

dnf install -y \
  git \
  zsh \
  tmux \
  nvim \
  shairport-sync \
  avahi-daemon \
  helium-bin \
  zsh-syntax-highlighting \
  noctalia-hyprland-meta

# Download Signal for Aarch64

cd "$HOME/Desktop/"
curl -L -o signal-desktop-beta.AppImage https://updates.signal.org/desktop/signal-desktop-beta_arm64.AppImage

curl -o signal-appimage.asc https://updates.signal.org/static/desktop/appimage.asc
gpg --import signal-appimage.asc

curl -L -O https://updates.signal.org/desktop/signal-desktop-beta_arm64.AppImage.gpg
gpg --verify signal-desktop-beta_arm64.AppImage.gpg signal-desktop-beta.AppImage

chmod +x signal-desktop-beta.AppImage

cd "$CURRENT_DIR"

# Fonts

cp -n "$HOME/Documents/dev/Fonts/SFMono.ttf" "$HOME/.local/share/fonts/SFMono.ttf"
cp -n "$HOME/Documents/dev/Fonts/FantasqueMono.ttf" "$HOME/.local/share/fonts/FantasqueMono.ttf"

# Symlinks

CONFIGS=(
	"git/.gitconfig:$HOME/.gitconfig"
	"zsh/.zshrc:$HOME/.zshrc"
	"tmux/.tmux.conf:$HOME/.tmux.conf"
	"nvim:$HOME/.config/nvim"
    "kitty/kitty.conf:$HOME/.config/kitty/kitty.conf"
)

for entry in "${CONFIGS[@]}"; do
   src="${entry%%:*}"
   dest="${entry##*:}"
   mkdir -p "$(dirname "$dest")"

   ln -sf "$CURRENT_DIR/$src" "$dest"

   if [ -L "$dest" ]; then
     echo "OK   $dest -> $(readlink "$dest")"
   elif [ -e "$dest" ]; then
     echo "! $dest exists but is NOT a symlink"
   else
     echo "ERROR $dest does not exist"
 fi
done

# Hyprland doesn't like symlinks

COPIES=(
	"hypr/hyprland.lua:$HOME/.config/hypr/hyprland.lua"
  	"hypr/hyprpaper.conf:$HOME/.config/hypr/hyprpaper.conf"
	"hypr/wallpaper.jpg:$HOME/.config/hypr/wallpaper.jpg"
    "AirPlay/shairport-sync.conf:/etc/shairport-sync.conf"
)

for entry in "${COPIES[@]}"; do
	src="${entry%%:*}"
	dest="${entry##*:}"
	mkdir -p "$(dirname "$dest")"

	cp "$CURRENT_DIR/$src" "$dest"

	if [ -f "$dest" ]; then
		echo "OK   $dest (copied)"
	else
		echo "ERROR failed to copy $dest"
	fi
done

# Enable shairport
systemctl restart shairport-sync

# Set zsh as default shell
chsh -s /bin/zsh

