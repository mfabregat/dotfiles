# su -
# apt install sudo
# usermod -aG sudo marc
# newgrp

sudo dpkg-reconfigure locales
sudo update-locale LANG=es_ES.UTF-8 LC_MESSAGES=en_US.UTF-8

sudo apt-get update && sudo apt-get upgrade
sudo apt install curl git stow flatpak wl-clipboard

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

flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak install flathub com.spotify.Client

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
# To activate in current session
newgrp docker
