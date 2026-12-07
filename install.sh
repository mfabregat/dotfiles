# su -
# apt install sudo
# usermod -aG sudo marc
# newgrp

sudo dpkg-reconfigure locales
sudo update-locale LANG=es_ES.UTF-8 LC_MESSAGES=en_US.UTF-8

sudo apt-get update && sudo apt-get upgrade
sudo apt install curl git stow flatpak wl-clipboard ripgrep fd-find unzip
# Debian ships fd as fdfind
mkdir -p ~/.local/bin && ln -sf "$(command -v fdfind)" ~/.local/bin/fd

cd ~ && git clone https://github.com/mfabregat/dotfiles -b debian && cd dotfiles
stow bash

/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/mkasberg/ghostty-ubuntu/HEAD/install.sh)"
cd ~/dotfiles && stow ghostty

# Helium Browser
curl -fsSL https://raw.githubusercontent.com/imputnet/helium-linux/main/pubkey.asc | sudo gpg --dearmor -o /usr/share/keyrings/helium.gpg
echo "deb [signed-by=/usr/share/keyrings/helium.gpg] https://pkg.helium.computer/deb stable main" | sudo tee /etc/apt/sources.list.d/helium.list
sudo apt update && sudo apt install helium-bin

# Default browser, video player and terminal (~/.config/mimeapps.list, xdg-terminals.list)
cd ~/dotfiles && stow xdg

# Follow https://wiki.debian.org/NvidiaGraphicsDrivers

# Download latest .deb from https://code.visualstudio.com/
sudo apt install ./code*.deb
cd ~/dotfiles && stow code

flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
grep -vE '^\s*(#|$)' ~/dotfiles/flatpak-apps.txt | xargs flatpak install -y flathub
# Per-app flatpak override: force X11, which also drops the titlebar (see README)
cd ~/dotfiles && stow spotify

# GNOME extensions (gnome-extensions.txt), before the dconf load: `gnome.sh`
# filters enabled-extensions down to what is installed. Unzipped by hand because
# `gnome-extensions install` rejects ego zips ("Can't recursively copy directory").
while read -r uuid tag; do
    case "$uuid" in ''|\#*) continue ;; esac
    dest="$HOME/.local/share/gnome-shell/extensions/$uuid"
    tmp=$(mktemp -d)
    curl -fsSL -o "$tmp/ext.zip" "https://extensions.gnome.org/download-extension/$uuid.shell-extension.zip?version_tag=$tag"
    rm -rf "$dest" && mkdir -p "$dest" && unzip -q "$tmp/ext.zip" -d "$dest" && rm -rf "$tmp"
done < ~/dotfiles/gnome-extensions.txt

# Wallpaper plus the dconf dump (which re-enables the extensions above).
# Extension and shell-theme changes need a logout.
cd ~/dotfiles && stow gnome
./gnome.sh load

# Install Pi
curl -fsSL https://pi.dev/install.sh | sh
cd ~/dotfiles && stow pi

# Install Herdr (terminal workspace manager for agents)
curl -fsSL https://herdr.dev/install.sh | sh
cd ~/dotfiles && stow herdr
# Writes ~/.pi/agent/extensions/herdr-agent-state.ts (a symlink target in ~/dotfiles/pi)
herdr integration install pi

ssh-keygen -t ed25519 -C "olorin"
# Identity + init.defaultBranch; stow instead of `git config --global` so the
# symlink survives (git would rewrite ~/.gitconfig and break the link)
cd ~/dotfiles && stow git

# Install docker
wget -q -O - https://get.docker.com | sudo bash
sudo usermod -aG docker $USER

# NVIDIA container runtime, so `--runtime=nvidia` containers work
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
sudo apt update && sudo apt install -y nvidia-container-toolkit
sudo tee /etc/docker/daemon.json >/dev/null <<'EOF'
{
  "runtimes": {
    "nvidia": {
      "args": [],
      "path": "nvidia-container-runtime"
    }
  }
}
EOF
sudo systemctl restart docker

# To activate in current session
newgrp docker
