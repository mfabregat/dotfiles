# Dotfiles

This repository contains my personal dotfiles and configuration files for various tools and applications.

## Installation

The only dependencies are `git` and `stow`. You can install them using your package manager. For example, on Ubuntu, you can run:

```bash
sudo apt update
sudo apt install git stow
```

## Usage

To install the dotfiles, clone this repository and use `stow` to create symlinks in your home directory:

```bash
cd ~
git clone https://github.com/mfabregat/dotfiles
cd ~/dotfiles
stow package
```

## Adding a new config

To add a new configuration file, simply create the file in the corresponding package directory and then run `stow` to create the symlink. For example, for `package`:

```bash
mkdir -p ~/dotfiles/package/.config
mv ~/.config/package ~/dotfiles/package/.config/
# You may need to move more files depending on the package configuration structure
cd ~/dotfiles
stow package
```

## Pi

Pi's agent directory (`~/.pi/agent`) is managed as the `pi` package. After `stow pi`, these are symlinked into this repo:

| Path | Notes |
|---|---|
| `.pi/agent/settings.json` | Preferences (default model, `enabledModels`, TUI mode). Pi appends `lastChangelogVersion` on upgrade, so expect a one-line diff after updates. |
| `.pi/agent/APPEND_SYSTEM.md` | Extra system-prompt instructions. |
| `.pi/agent/extensions/` | Extensions. |

Deliberately **not** tracked: `auth.json` (credentials), `sessions/`, `models-store.json`, `trust.json`, `bin/`, `npm/`, and extension-local configs. See `pi/.gitignore`.

### Restoring Pi on a new machine

```bash
curl -fsSL https://pi.dev/install.sh | sh
cd ~/dotfiles && stow pi
pi   # then /login to authenticate
```

### Credentials

API keys are never committed. `auth.json` is git-ignored and lives only on the machine. Authenticate with `/login` (the key is stored in `auth.json`, mode 600), or export a provider variable before starting Pi — for `opencode-go` that is `OPENCODE_API_KEY`:

```bash
export OPENCODE_API_KEY="$(cat ~/.pi/opencode-go.key)"   # keep that file out of git
```

If you ever want the credential *wiring* backed up (for example with many providers), Pi accepts a command instead of a literal key in `auth.json`:

```json
{ "opencode-go": { "type": "api_key", "key": "!gpg -dq ~/.secrets/opencode-go.gpg" } }
```

That file is still not committed as a symlink target — commit a template instead, so an OAuth `/login` never writes a live token into this public repo.

## GNOME and Ubuntu settings

Because GNOME settings are stored in a binary database (`dconf`) under `~/.config/dconf/user`, they cannot be symlinked directly via Stow. A helper script manages syncing these settings as a plain text `.ini` file.

To save your current GNOME settings to the repository, run:

```bash
./gnome.sh save
```

To restore the settings from the repository, run:

```bash
./gnome.sh load
```
