# Dotfiles

This repository contains my personal dotfiles and configuration files for various tools and applications.

## Installation

`./install.sh` turns a fresh Debian 13 (trixie) GNOME install into this setup. It is convergent: every step checks the current state first, so a second run is nearly a no-op.

Ubuntu is supported on a best-effort basis: the vendor repository paths and suites are derived from `/etc/os-release` (tested against Ubuntu 24.04/26.04 package indexes), but only Debian 13 has been run end to end.

### Quick start

```bash
sudo apt update && sudo apt install -y git
git clone https://github.com/mfabregat/dotfiles ~/dotfiles
cd ~/dotfiles
./install.sh --dry-run    # print every step first
./install.sh
```

The account running it must be in the `sudo` group. The script asks for the sudo password once and refreshes it between modules. If it stops, fix the problem and re-run with `--only <module>`.

Nothing secret is written into this repo: API keys stay in `~/.pi/agent/auth.json` and SSH keys in `~/.ssh`. The installer creates the SSH key (unencrypted, so it can run unattended) but uploading the public key to GitHub and all logins stay manual — see the checklist at the end.

### Flags

| Flag | Effect |
|---|---|
| `-n`, `--dry-run` | Print commands, change nothing |
| `--only LIST` | Run only these modules (comma separated) |
| `--skip LIST` | Skip these modules (comma separated) |
| `-l`, `--list` | List modules |
| `-h`, `--help` | Usage |

### Modules

Run in this order; `--only`/`--skip` take the names in the first column.

| Module | What it does |
|---|---|
| `upgrade` | `apt-get update` + `full-upgrade` |
| `base` | curl/git/stow/flatpak/jq/rg/fd/unzip/dconf-cli/btop/tmux/openssh-client/build-essential, the `fdfind` → `fd` link, `es_ES.UTF-8` + `LC_MESSAGES=en_US.UTF-8` |
| `ssh` | creates `~/.ssh/id_ed25519` (comment = hostname, no passphrase) if missing |
| `fonts` | JetBrainsMono and Noto Nerd Fonts into `~/.local/share/fonts` |
| `vscode` | VS Code from Microsoft's apt repo (deb822) |
| `helium` | Helium Browser from `pkg.helium.computer` (deb822) |
| `ghostty` | Ghostty from the ghostty-ubuntu `.deb` build for this release |
| `tailscale` | Tailscale from `pkgs.tailscale.com` (systemd service, no login) |
| `docker` | Docker CE from Docker's apt repo, `docker` group, plus the NVIDIA container runtime when a GPU is present |
| `nvidia` | NVIDIA 595 from NVIDIA's CUDA repo; **skipped automatically when `lspci` shows no NVIDIA GPU** |
| `flatpak` | Flathub remote + every app in `install/flatpak-apps.txt` (system-wide) |
| `dotfiles` | `stow --restow` for every package except `helium` |
| `agents` | Node 22 (NodeSource) for pi, pi, herdr, `herdr integration install pi`, the Auto Title plugin |
| `gnome_desktop` | extensions from `install/gnome-extensions.txt`, `./gnome.sh load`, then enables each extension |
| `verify` | Checks the results and prints the manual checklist |

### Linting

```bash
docker run --rm -v "$PWD":/mnt -w /mnt koalaman/shellcheck:stable \
  -x install.sh install/*.sh gnome.sh
```

### Re-runs and conflicts

- Packages are installed only when `dpkg` says they are missing; apt sources are rewritten only when their content differs, and the old `.list` variants are removed once the deb822 `.sources` file exists.
- `stow --restow` is used, so links are refreshed rather than recreated. If a real (non-symlink) file is in the way, it is moved to `~/.dotfiles-backup-<timestamp>/`; a file that is byte-identical to the repo copy is simply replaced with a link.
- The run stops at the first failed module and tells you how to resume:

```bash
./install.sh --list
./install.sh --only dotfiles
```

### Details worth knowing

- `upgrade` runs a full upgrade first, so third-party packages are built against current libraries. Kernel upgrades may require a reboot (the checklist says so).
- Locale is configurable without editing the script: `DOTFILES_LOCALE_LANG=en_GB.UTF-8 ./install.sh --only base`. It uses `/etc/locale.gen` + `locale-gen`, then `localectl` (falling back to `update-locale` outside a systemd session), never the interactive `dpkg-reconfigure`.
- `ssh` only creates the key when `~/.ssh/id_ed25519` is missing. The key has no passphrase; add one later with `ssh-keygen -p -f ~/.ssh/id_ed25519` (you will be asked for it on every use).
- `fonts` accepts `DOTFILES_NERD_FONTS="JetBrainsMono"` to skip the (large) Noto download. Fonts that are already in `~/.local/share/fonts` are adopted instead of downloaded again.
- `docker` adds you to the `docker` group; the group only applies after a new login. With an NVIDIA GPU it also installs `nvidia-container-toolkit` and runs `nvidia-ctk runtime configure --runtime=docker` (it merges `/etc/docker/daemon.json` and restarts the daemon).
- `nvidia` installs the CUDA keyring, the pinning package for branch 595, and `nvidia-open` (open kernel modules, correct for Turing and newer). Secure Boot MOK enrollment and the reboot stay manual. `/etc/modprobe.d/nvidia-open.conf` is written only when absent (suspend/VRAM tuning used on this machine). `DOTFILES_GPU=0` forces the NVIDIA detection off (containers/VMs exposing host PCI devices, or opting out) and `DOTFILES_GPU=1` forces it on.
- `flatpak` installs system-wide (`sudo flatpak install --system --noninteractive`), so the apps are available to every user and the progress output stays to one line per ref; the Spotify X11 override is a user override and comes from the `spotify` stow package.
- `agents` ensures Node ≥ 22.19 + npm from the NodeSource apt repo (Debian 13 ships 20.19, Ubuntu 24.04 ships 18.x, and pi's own installer only installs Node after an interactive prompt), then downloads the pi/herdr installers and runs them locally (never `curl | sh`), with `setsid` so pi's installer does not stop to offer its TUI. `herdr integration install pi` writes into `~/.pi/agent/extensions`, which is a symlink into this repo — that file is tracked on purpose (see the Herdr section).
- `gnome_desktop` needs a running GNOME session for `dconf load`; over SSH it is skipped with a warning and the checklist reminds you to run `./gnome.sh load` later. After loading, each pinned extension is enabled explicitly with `gnome-extensions enable` (the dump already lists them, but a shell that was running before the zips were unzipped may ignore new ones). Media Controls has no panel button until an MPRIS player (Spotify, VLC, ...) is running. The `version_tag` pins in `install/gnome-extensions.txt` are for GNOME 48 (Debian 13); re-pin them for another GNOME release.
- `base` includes `build-essential` (`make` + `g++` + libc headers). Native Node modules built with `node-gyp` compile from source when no prebuild matches the platform/ABI, and the toolchain is not part of a stock Debian desktop: without it, `hermes desktop` fails in `node-pty`'s install step with `gyp ERR! stack Error: not found: make`.
- `verify` exits non-zero only for things the installer was supposed to do. Logins, reboots, Secure Boot, `/etc/fstab` disks, monitor layout, and browser/flatpak accounts are printed as a manual checklist.

## Usage

For a single package, use `stow` directly:

```bash
cd ~/dotfiles
stow package            # link ~/.config/package -> ~/dotfiles/package/.config/package
stow -D package         # remove the links
stow -R package         # restow (refresh links)
```

`helium` is not stowed (see below); `install.sh` skips it.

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

Herdr is the terminal workspace manager that the Pi integration reports agent state to. The `herdr` package stows two files:

| Path | Notes |
|---|---|
| `.config/herdr/config.toml` | Theme (`gruvbox`), `status_indicators = "symbols"`, system toast delivery. |
| `.config/herdr-auto-title/config.env` | Auto Title plugin settings: session-only naming, no tab position (see below). |

Deliberately **not** tracked: `session.json` and `session-snapshots/` (live workspaces and panes), `*.log`, the `herdr*.sock` sockets, `plugins/` and `plugins.json` (20+ MB GitHub checkouts keyed by absolute machine paths), `config.toml.bak*`, and Auto Title's `manual-names.json` plus `instances/` (live state living beside the linked `config.env`). See `herdr/.gitignore`.

Changing a setting from Herdr's own UI rewrites `config.toml` through a temp file, which replaces the stow symlink with a regular file. When that happens `ls -l ~/.config/herdr/config.toml` shows a plain file and the repo copy goes stale (this already happened once: `delivery` was `herdr` in the repo while the live file had moved on to `terminal`). Sync it back with:

```bash
cp ~/.config/herdr/config.toml ~/dotfiles/herdr/.config/herdr/config.toml
rm ~/.config/herdr/config.toml && cd ~/dotfiles && stow herdr
```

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

### Auto Title settings

Auto Title has no title template: the `›` separator and the
`position · dir › branch › agent › detail` order are compiled into the plugin.
It is configured by environment variables in a `config.env`, never in a shell
profile, read once at startup from the first of `$XDG_CONFIG_HOME/herdr-auto-title`,
`~/.config/herdr-auto-title`, `~/Library/Application Support` (macOS) — the
directory `herdr plugin list` prints is **not** read. `stow herdr` links
`~/.config/herdr-auto-title/config.env`; the repo copy sets two settings:
`HERDR_AUTO_TITLE_SESSION_ONLY=true`, so a tab or pane is named from its agent
session's own title (Pi's session name here) and nothing else — no directory,
branch, process or terminal title stands in — and
`HERDR_AUTO_TITLE_POSITION=false`, so the tab's position and its `·` are left
off as well. The directory, branch, icon, status-mark and pane-ID switches that
shape the string otherwise are listed in the plugin's `config.env.example`.
Apply a change with:

```bash
herdr plugin action invoke herdr.auto-title.restart
```

## Desktop defaults (xdg)

App associations live in `~/.config` rather than dconf, so they get their own package:

| Path | Contents |
|---|---|
| `.config/mimeapps.list` | Helium for http/https/html/mailto, VLC for `video/mp4`. |
| `.config/xdg-terminals.list` | Ghostty as the XDG terminal. |

Both targets must be installed for the associations to resolve: `install.sh` installs Helium, and VLC comes from the flatpak list.

The `helium/` package is **not** stowed. It holds a Chromium `Preferences` snapshot, which the browser rewrites continuously (and replaces on exit, clobbering any symlink), plus a theme manifest that no longer exists in the live profile.

## VS Code

`~/.config/Code` is stowed as the `code` package, which means the whole directory is one symlink into this repo — and VS Code writes its live profile *through* it (caches, `logs/`, `Crashpad/`, `Local Storage`, `globalStorage`, `workspaceStorage`, `History`, `sync`, cookies, locks). On a first boot that is ~70 MB landing inside the checkout.

Only the user config is tracked:

| Path | Contents |
|---|---|
| `.config/Code/User/settings.json` | Editor preferences. |
| `.config/Code/User/keybindings.json` | Keybindings. |
| `.config/Code/User/tasks.json` | Task definitions. |
| `.config/Code/User/snippets/` | Snippets (empty for now; tracked if you add some). |

`code/.gitignore` **whitelists** those instead of blacklisting the runtime junk, so `git add code` stays safe even after a VS Code upgrade invents new cache directories. `.gitignore` is in Stow's default ignore list, so it is not linked into `~/.config/Code`. The ignored files are live application state, not garbage to delete — leave them in place.

## Git

`~/.gitconfig` is stowed from the `git` package and holds the commit identity plus `init.defaultBranch = main`. Don't set it with `git config --global`, which rewrites the file and replaces the symlink — edit `git/.gitconfig` in the repo instead.

## Spotify

Spotify has no titlebar because it runs as an X11 client, not because of an app config file or a GNOME extension. That is set once, at the flatpak level:

| Path | Contents |
|---|---|
| `spotify/.local/share/flatpak/overrides/com.spotify.Client` | `[Context]` / `sockets=x11;!wayland;` |

Every launch path picks it up with no per-launcher flags: app grid, dock, `spotify:` URIs, and the `<Super>s` keybinding, which is just `flatpak run com.spotify.Client` (recorded in the dconf dump).

The mechanism: an X11 client is reparented into a `mutter-x11-frames` window, and mutter allocates no titlebar area for a maximized window — `_NET_FRAME_EXTENTS` is `0,0,0,0` and the frame equals the client size. Unmaximize and the titlebar returns; maximize and it disappears. Verify with:

```bash
flatpak override --user --show com.spotify.Client
flatpak run --command=sh com.spotify.Client -c 'echo "$DISPLAY / ${WAYLAND_DISPLAY:-no-wayland}"'
```

`flatpak override` rewrites that file and can replace the stow symlink, so prefer editing the repo copy and re-running `stow spotify`. Undo everything with `flatpak override --user --reset com.spotify.Client`.

Tracked: the per-user prefs, stowed from `spotify/.var/app/com.spotify.Client/config/spotify/Users/marcfj98-user/prefs`. That file holds `ui.minimize_to_tray=true`, `ui.hide_hpto`, the audio quality and the player volume — no credentials. Spotify rewrites it when a setting changes (and can replace the symlink); if `ls -l` shows a plain file, move the new values over the repo copy and `stow -R spotify`.

Not tracked: the main `~/.var/app/com.spotify.Client/config/spotify/prefs` — it mixes window geometry with `autologin.blob`/`autologin.saved_credentials`.

## GNOME settings (Debian/Ubuntu)

Because GNOME settings are stored in a binary database (`dconf`) under `~/.config/dconf/user`, they cannot be symlinked directly via Stow. `gnome.sh` syncs them as a plain-text dump:

```bash
./gnome.sh save              # save the live /org/gnome/ settings to the repo
./gnome.sh diff              # show what differs from the saved file
./gnome.sh load --dry-run    # preview a restore
./gnome.sh load              # apply the saved file
```

`save` filters enabled/disabled extension lists down to the extensions installed on the current machine, so an Ubuntu config does not try to load Ubuntu-only extensions on Debian. Use `./gnome.sh save --raw` to keep the exact list. Extension and shell-theme changes may need a logout to take effect.

### Extensions

`install/gnome-extensions.txt` pins the extensions this machine loads, by `uuid` and extensions.gnome.org's immutable `version_tag`:

| Extension | Purpose |
|---|---|
| `appindicatorsupport@rgcjonas.gmail.com` | system tray (StatusNotifierItem); on this machine only Spotify publishes one |
| `mediacontrols@cliffniff.github.com` | MPRIS media-player controls in the panel |

`install.sh` downloads each zip and unzips it into `~/.local/share/gnome-shell/extensions/<uuid>`, which has to happen before `./gnome.sh load` because `gnome.sh save` filters `enabled-extensions` down to what is installed. Their own settings are already part of the dump (`[shell/extensions/appindicator]`, `[shell/extensions/mediacontrols]`). `gnome-extensions install` is deliberately not used: it rejects ego zips with “Can’t recursively copy directory”. Because of that, the installer runs `glib-compile-schemas` on `schemas/` when the zip ships only the XML (Media Controls does; AppIndicator ships the compiled file, Extension Manager compiles it) — without it the shell disables the extension with `GLib.FileError: Failed to open .../gschemas.compiled`. To re-pin after an update, use the `curl … | jq -r .download_url` line at the top of `install/gnome-extensions.txt`.

The wallpaper itself is a normal file and *is* stowed: the dump points `picture-uri` at `file://$HOME/.config/background`, so the `gnome` package links `gnome/.config/background` from this repo. The dump was saved on a machine where the home was `/home/marc` (wallpaper and some file-dialog history still say so), and `gnome.sh load`/`diff` rewrite the `/home/<user>` prefix to the current `$HOME` before applying or comparing — no edit needed for a different username. `gnome/.stow-local-ignore` keeps the dconf dump out of the link set (it is metadata for `gnome.sh`). Changing the wallpaper through Settings may rewrite that file and replace the symlink; move the new image over the repo copy and re-run `stow gnome` if it does.

Not covered by `gnome.sh` or this package: the monitor layout, which lives in `~/.config/monitors.xml` (copy it by hand on a new machine).

Before `load`, the live settings are backed up under `$XDG_STATE_HOME/dotfiles/gnome/backups/` (default `~/.local/state/...`), keeping the last 10. Pass a backup file to `load` to restore it:

```bash
./gnome.sh load ~/.local/state/dotfiles/gnome/backups/gnome-settings-YYYYMMDD-HHMMSS.XXXXXX.ini
```
