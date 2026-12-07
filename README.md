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

`install.sh` is the full crib sheet for a fresh Debian/Ubuntu machine: packages, flatpaks (from `flatpak-apps.txt`), the Docker NVIDIA runtime, and a `stow` call for every package except `helium` (see below).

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
| `.pi/agent/extensions/` | Extensions, including `session-title.ts`. |

Deliberately **not** tracked: `auth.json` (credentials), `sessions/`, `models-store.json`, `trust.json`, `bin/`, `npm/`, and extension-local configs. See `pi/.gitignore`.

### Session names

`extensions/session-title.ts` names each session from its first real prompt and re-titles it when the work moves on:

- The title comes from `opencode-go/deepseek-v4.1-flash` (6 words, capped at 40 characters), falling back to the prompt's first line if the call fails.
- A drift check runs every 3 prompts with the `opencode-go/jev-1.14` classifier; above 0.85 probability of a new task, the session is re-titled from the latest prompt. Only names this extension set are ever replaced.
- The name is mirrored into the terminal title as `name — dir`.

It replaces `@nicknisi/pi-session-name`, which named sessions with a verbatim copy of the prompt on `opencode-go`: the provider rejects side requests without the `x-opencode-session` header (`400 MissingSessionID`), and that package never passes the session id. `session-title.ts` passes it as the `sessionId` stream option to `modelRegistry.complete()`; keep that argument if you edit the title call.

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

## Herdr

Herdr is the terminal workspace manager that the Pi integration reports agent state to. The `herdr` package stows a single file:

| Path | Notes |
|---|---|
| `.config/herdr/config.toml` | Theme (`gruvbox`), `status_indicators = "symbols"`, system toast delivery. |

Deliberately **not** tracked: `session.json` and `session-snapshots/` (live workspaces and panes), `*.log`, the `herdr*.sock` sockets, `plugins/` and `plugins.json` (20+ MB GitHub checkouts keyed by absolute machine paths), and `config.toml.bak*`. See `herdr/.gitignore`.

### Restoring Herdr on a new machine

```bash
curl -fsSL https://herdr.dev/install.sh | sh
cd ~/dotfiles && stow herdr
herdr integration install pi
```

`herdr integration install pi` writes `~/.pi/agent/extensions/herdr-agent-state.ts`. That directory is a symlink into this repo, so the generated file lands in `pi/.pi/agent/extensions/` and is tracked on purpose: `herdr integration status` reports the installed version, and a Herdr upgrade shows up as a reviewable diff. Don't hand-edit it — the file is overwritten on reinstall/update; put custom behaviour in a separate extension instead.

Plugins are not captured by `config.toml`. The only one installed here is Auto Title:

```bash
herdr plugin install kryptamine/herdr-auto-title --ref stable
```

## Desktop defaults (xdg)

App associations live in `~/.config` rather than dconf, so they get their own package:

| Path | Contents |
|---|---|
| `.config/mimeapps.list` | Helium for http/https/html/mailto, VLC for `video/mp4`. |
| `.config/xdg-terminals.list` | Ghostty as the XDG terminal. |

Both targets must be installed for the associations to resolve: `install.sh` installs Helium, and VLC comes from the flatpak list.

The `helium/` package is **not** stowed. It holds a Chromium `Preferences` snapshot, which the browser rewrites continuously (and replaces on exit, clobbering any symlink), plus a theme manifest that no longer exists in the live profile. Install the gruvbox theme from the Helium store instead.

## Git

`~/.gitconfig` is stowed from the `git` package and holds the commit identity plus `init.defaultBranch = main`. Don't set it with `git config --global`, which rewrites the file and replaces the symlink — edit `git/.gitconfig` in the repo instead.

## Spotify

Spotify has no titlebar because it is forced onto X11, not because of an app config file or a GNOME extension. An X11 client is reparented into a `mutter-x11-frames` window, and mutter allocates no titlebar area for a maximized window: `_NET_FRAME_EXTENTS` is `0,0,0,0` and the frame is exactly the client size. Unmaximize it and the titlebar comes back; maximize and it goes away again.

That launch command lives in two places:

| Where | Value |
|---|---|
| GNOME keybinding `custom2` (`<Super>s`) | in `gnome/.config/dconf/gnome-settings.ini`, restored by `./gnome.sh load` |
| `spotify/.local/share/applications/com.spotify.Client.desktop` | overrides the flatpak entry so the app grid, dock and `spotify:` URIs launch the same way |

Both run `flatpak run --socket=x11 --nosocket=wayland com.spotify.Client`. Without the desktop override only the keybinding got the undecorated window, since the flatpak's own entry runs plain `flatpak run com.spotify.Client` and lands on Wayland. Check the resolved entry with:

```bash
python3 -c 'from gi.repository import Gio; print(Gio.DesktopAppInfo.new("com.spotify.Client.desktop").get_commandline())'
```

Not tracked: `~/.var/app/com.spotify.Client/config/spotify/prefs` — it mixes window geometry with `autologin.blob`/`autologin.saved_credentials`.

## GNOME settings (Debian/Ubuntu)

Because GNOME settings are stored in a binary database (`dconf`) under `~/.config/dconf/user`, they cannot be symlinked directly via Stow. `gnome.sh` syncs them as a plain-text dump:

```bash
./gnome.sh save              # save the live /org/gnome/ settings to the repo
./gnome.sh diff              # show what differs from the saved file
./gnome.sh load --dry-run    # preview a restore
./gnome.sh load              # apply the saved file
```

`save` filters enabled/disabled extension lists down to the extensions installed on the current machine, so an Ubuntu config does not try to load Ubuntu-only extensions on Debian. Use `./gnome.sh save --raw` to keep the exact list. Extension and shell-theme changes may need a logout to take effect.

The wallpaper itself is a normal file and *is* stowed: the dump points `picture-uri` at `file:///home/marc/.config/background`, so the `gnome` package links `gnome/.config/background` from this repo. `gnome/.stow-local-ignore` keeps the dconf dump out of the link set (it is metadata for `gnome.sh`). Changing the wallpaper through Settings may rewrite that file and replace the symlink; move the new image over the repo copy and re-run `stow gnome` if it does.

Not covered by `gnome.sh` or this package: the monitor layout, which lives in `~/.config/monitors.xml`.

Before `load`, the live settings are backed up under `$XDG_STATE_HOME/dotfiles/gnome/backups/` (default `~/.local/state/...`), keeping the last 10. Pass a backup file to `load` to restore it:

```bash
./gnome.sh load ~/.local/state/dotfiles/gnome/backups/gnome-settings-YYYYMMDD-HHMMSS.XXXXXX.ini
```
