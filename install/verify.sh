#!/usr/bin/env bash
#
# Module: verify
# Final checks plus the manual checklist. Fails the run only for things the
# installer was supposed to do (missing commands, missing symlinks, missing
# flatpaks). Login-ish steps are listed as manual.

VERIFY_PROBLEMS=()
STOW_TARGETS=(
    .bashrc
    .bash_aliases
    .gitconfig
    .config/Code/User/settings.json
    .config/background
    .config/ghostty/config.ghostty
    .config/herdr/config.toml
    .config/mimeapps.list
    .config/xdg-terminals.list
    .local/share/flatpak/overrides/com.spotify.Client
    .pi/agent/settings.json
)

verify_ok() { printf '    ok     %s\n' "$*"; }
verify_miss() {
    printf '    MISS   %s\n' "$*"
    VERIFY_PROBLEMS+=("$*")
}
verify_skip() { printf '    skip   %s\n' "$*"; }

MANUAL_N=0
manual_item() {
    MANUAL_N=$((MANUAL_N + 1))
    printf '  %d. %s\n' "$MANUAL_N" "$1"
}

module_verify() {
    log "checking commands"
    check_command base git
    check_command base stow
    check_command base curl
    check_command base jq
    check_command base rg
    check_command base fd
    check_command vscode code
    check_command helium helium
    check_command ghostty ghostty
    check_command docker docker
    check_command tailscale tailscale
    check_command agents pi
    check_command agents herdr

    check_stow_links
    check_flatpak_apps
    check_docker_group
    check_gnome_extensions
    check_nvidia_driver

    printf '\n'
    if [ "${#VERIFY_PROBLEMS[@]}" -gt 0 ]; then
        warn "verification found ${#VERIFY_PROBLEMS[@]} problem(s)"
        print_manual_checklist
        return 1
    fi
    verify_ok "all automated checks passed"
    print_manual_checklist
}

check_command() {
    local module=$1 cmd=$2
    if ! module_selected "$module"; then
        verify_skip "$cmd (module $module not selected)"
        return 0
    fi
    if have "$cmd"; then
        verify_ok "$cmd on PATH"
    else
        verify_miss "$cmd is missing (module $module)"
    fi
}

check_stow_links() {
    if ! module_selected dotfiles; then
        return 0
    fi

    log "checking dotfile symlinks"
    local target resolved
    for target in "${STOW_TARGETS[@]}"; do
        if [ ! -e "$HOME/$target" ] && [ ! -L "$HOME/$target" ]; then
            verify_miss "$target is missing"
            continue
        fi
        # stow may link a parent directory instead of each file, so resolve the
        # path: anything that lands inside the repo is correctly stowed.
        resolved=$(readlink -f -- "$HOME/$target" 2>/dev/null || true)
        case "$resolved" in
        "$DOTFILES_DIR"/*)
            verify_ok "$target -> ${resolved#"$DOTFILES_DIR"/}"
            ;;
        *)
            verify_miss "$target is not a stow symlink (resolves to $resolved)"
            ;;
        esac
    done
}

check_flatpak_apps() {
    if ! module_selected flatpak; then
        return 0
    fi
    if ! have flatpak; then
        verify_miss "flatpak is missing (module flatpak)"
        return 0
    fi
    [ -f "$DOTFILES_DIR/install/flatpak-apps.txt" ] || return 0

    log "checking flatpaks"
    local app
    while IFS= read -r app; do
        if flatpak info "$app" >/dev/null 2>&1; then
            verify_ok "flatpak $app"
        else
            verify_miss "flatpak $app is not installed"
        fi
    done < <(grep -vE '^[[:space:]]*(#|$)' "$DOTFILES_DIR/install/flatpak-apps.txt")
}

check_docker_group() {
    if ! module_selected docker; then
        return 0
    fi
    if [ "$(id -u)" -eq 0 ]; then
        return 0
    fi
    local groups
    groups=$(id -nG "$TARGET_USER" 2>/dev/null || true)
    case " $groups " in
    *" docker "*)
        verify_ok "user $TARGET_USER is in the docker group"
        ;;
    *)
        # Not a failure: usermod already ran, the group only appears after login.
        verify_skip "docker group needs a new login (added, not yet active)"
        ;;
    esac
}

check_gnome_extensions() {
    if ! module_selected gnome_desktop; then
        return 0
    fi
    [ -f "$DOTFILES_DIR/install/gnome-extensions.txt" ] || return 0

    log "checking GNOME extensions"
    local uuid
    while read -r uuid _; do
        case "$uuid" in
        '' | '#'*) continue ;;
        esac
        if [ -f "$GNOME_EXT_DIR/$uuid/metadata.json" ]; then
            verify_ok "extension $uuid"
        else
            verify_miss "extension $uuid is not installed"
        fi
    done <"$DOTFILES_DIR/install/gnome-extensions.txt"
}

check_nvidia_driver() {
    if ! nvidia_gpu_present; then
        return 0
    fi
    if have nvidia-smi && nvidia-smi >/dev/null 2>&1; then
        verify_ok "NVIDIA driver $(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -n1)"
    elif module_selected nvidia; then
        verify_skip "NVIDIA driver installed but not loaded yet (reboot)"
    else
        verify_skip "NVIDIA GPU present, module nvidia not selected"
    fi
}

print_manual_checklist() {
    MANUAL_N=0
    printf '\nManual steps remaining:\n'

    if [ -f /var/run/reboot-required ]; then
        manual_item "Reboot (a kernel or system library was upgraded)."
    fi

    if module_selected nvidia && nvidia_gpu_present; then
        if ! have nvidia-smi || ! nvidia-smi >/dev/null 2>&1; then
            manual_item "Reboot to load the NVIDIA modules, then check: nvidia-smi"
        fi
        local sb_state
        sb_state=$(mokutil --sb-state 2>/dev/null || true)
        if [[ $sb_state == *"SecureBoot enabled"* ]]; then
            manual_item "Secure Boot is on: enroll the DKMS MOK key at boot (mokutil --list-new)."
        fi
    fi

    if module_selected docker; then
        local groups
        groups=$(id -nG "$TARGET_USER" 2>/dev/null || true)
        case " $groups " in
        *" docker "*) ;;
        *) manual_item "Log out and back in so the docker group applies to $TARGET_USER." ;;
        esac
    fi

    if module_selected gnome_desktop; then
        manual_item "Log out and back in for GNOME extensions and the shell theme."
    fi

    if [ ! -f "$HOME/.ssh/id_ed25519.pub" ]; then
        manual_item "Create an SSH key: ssh-keygen -t ed25519 -C \"$(hostname)\", then add ~/.ssh/id_ed25519.pub to GitHub."
    else
        manual_item "Add this key to GitHub if it is not there yet: ~/.ssh/id_ed25519.pub"
    fi

    if module_selected agents && [ ! -f "$HOME/.pi/agent/auth.json" ]; then
        manual_item "Authenticate pi: run 'pi' and then /login (keys are never stored in this repo)."
    fi

    if module_selected tailscale && have tailscale; then
        if ! tailscale status >/dev/null 2>&1; then
            manual_item "Authenticate Tailscale: sudo tailscale up"
        fi
    fi

    if module_selected flatpak; then
        manual_item "Log in to the flatpak apps that need an account (Spotify, Obsidian, ...)."
    fi

    manual_item "Helium: install the gruvbox theme from the Helium store; the repo does not track browser profiles."
    manual_item "Extra disks: add them to /etc/fstab (see lsblk -f) and run mount -a."
    manual_item "Monitor layout is not tracked: ~/.config/monitors.xml."

    if module_selected gnome_desktop; then
        if ! dconf dump /org/gnome/ >/dev/null 2>&1; then
            manual_item "Apply GNOME settings from a desktop session: ./gnome.sh load"
        fi
    fi
}
