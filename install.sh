#!/usr/bin/env bash
#
# Convergent installer for this dotfiles repo.
#
# Safe to re-run: every module checks for the desired state first. Optional
# pieces can be skipped; a run that only touches one topic is possible with
# --only. See ./install.sh --help.
#
# Usage:
#   cd ~/dotfiles && ./install.sh
#   ./install.sh --dry-run
#   ./install.sh --only base,dotfiles
#   ./install.sh --skip nvidia,flatpak
#
set -euo pipefail
# The ERR trap has to fire inside module functions too.
set -o errtrace

DOTFILES_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
export DOTFILES_DIR
DRY_RUN=0
export DRY_RUN

# Instead of asking the user to re-login before the installer works, put the
# locations used by pi/herdr on PATH for this process.
PATH="$HOME/.local/bin:$HOME/.pi/agent/bin:$HOME/.local/share/pi-node/current/bin:$PATH"
export PATH

# shellcheck source=install/lib.sh
. "$DOTFILES_DIR/install/lib.sh"

MODULES=(
    upgrade
    base
    fonts
    vscode
    helium
    ghostty
    tailscale
    docker
    nvidia
    flatpak
    dotfiles
    agents
    gnome_desktop
    verify
)

module_description() {
    case "$1" in
    upgrade) printf 'apt-get update + full-upgrade' ;;
    base) printf 'base packages, fd alias, locales' ;;
    fonts) printf 'JetBrainsMono/Noto Nerd Fonts' ;;
    vscode) printf 'VS Code apt repository' ;;
    helium) printf 'Helium Browser apt repository' ;;
    ghostty) printf 'Ghostty terminal (.deb build)' ;;
    tailscale) printf 'Tailscale apt repository' ;;
    docker) printf 'Docker CE + NVIDIA container runtime' ;;
    nvidia) printf 'NVIDIA driver 595 (skipped without an NVIDIA GPU)' ;;
    flatpak) printf 'Flatpak, Flathub, install/flatpak-apps.txt' ;;
    dotfiles) printf 'stow every package' ;;
    agents) printf 'pi, herdr, herdr.pi integration' ;;
    gnome_desktop) printf 'GNOME extensions (install/gnome-extensions.txt) + dconf load' ;;
    verify) printf 'final checks and the manual checklist' ;;
    *) printf 'unknown module' ;;
    esac
}

usage() {
    cat <<EOF
Usage: ./install.sh [options]

Options:
  -n, --dry-run     Print what would run; make no changes
  --only LIST       Run only these modules (comma separated)
  --skip LIST       Skip these modules (comma separated)
  -l, --list        List modules and exit
  -h, --help        Show this help

Modules (in run order):
EOF
    local m
    for m in "${MODULES[@]}"; do
        printf '  %-14s %s\n' "$m" "$(module_description "$m")"
    done
    cat <<EOF

Examples:
  ./install.sh --dry-run
  ./install.sh --skip nvidia
  ./install.sh --only base,dotfiles,gnome_desktop
EOF
}

module_exists() {
    local m
    for m in "${MODULES[@]}"; do
        if [ "$m" = "$1" ]; then
            return 0
        fi
    done
    return 1
}

# Split a comma separated list into the global array NAMES.
split_list() {
    local list=$1 name
    local IFS=','
    for name in $list; do
        if [ -n "$name" ]; then
            NAMES+=("$name")
        fi
    done
}

ONLY=()
SKIP=()
NAMES=()
m=
while [ "$#" -gt 0 ]; do
    case "$1" in
    -n | --dry-run)
        DRY_RUN=1
        ;;
    --only)
        [ "$#" -ge 2 ] || die "--only needs a value"
        split_list "$2"
        [ "${#NAMES[@]}" -gt 0 ] || die "--only needs at least one module"
        ONLY+=("${NAMES[@]}")
        NAMES=()
        shift
        ;;
    --only=*)
        split_list "${1#*=}"
        [ "${#NAMES[@]}" -gt 0 ] || die "--only needs at least one module"
        ONLY+=("${NAMES[@]}")
        NAMES=()
        ;;
    --skip)
        [ "$#" -ge 2 ] || die "--skip needs a value"
        split_list "$2"
        [ "${#NAMES[@]}" -gt 0 ] || die "--skip needs at least one module"
        SKIP+=("${NAMES[@]}")
        NAMES=()
        shift
        ;;
    --skip=*)
        split_list "${1#*=}"
        [ "${#NAMES[@]}" -gt 0 ] || die "--skip needs at least one module"
        SKIP+=("${NAMES[@]}")
        NAMES=()
        ;;
    -l | --list)
        printf 'Available modules:\n'
        for m in "${MODULES[@]}"; do
            printf '  %-14s %s\n' "$m" "$(module_description "$m")"
        done
        exit 0
        ;;
    -h | --help)
        usage
        exit 0
        ;;
    *)
        usage >&2
        die "unknown argument: $1"
        ;;
    esac
    shift
done

# Validate the requested modules before doing anything else.
for name in "${ONLY[@]}" "${SKIP[@]}"; do
    if ! module_exists "$name"; then
        die "unknown module: $name (see --list)"
    fi
done

SELECTED=()
if [ "${#ONLY[@]}" -gt 0 ]; then
    SELECTED=("${ONLY[@]}")
else
    SELECTED=("${MODULES[@]}")
fi

# Apply --skip on top of the selection.
if [ "${#SKIP[@]}" -gt 0 ]; then
    filtered=()
    keep=1
    for m in "${SELECTED[@]}"; do
        keep=1
        for s in "${SKIP[@]}"; do
            if [ "$m" = "$s" ]; then
                keep=0
            fi
        done
        if [ "$keep" = 1 ]; then
            filtered+=("$m")
        fi
    done
    SELECTED=("${filtered[@]}")
fi

if [ "${#SELECTED[@]}" -eq 0 ]; then
    die "nothing to do: every module was skipped"
fi

CURRENT_MODULE=setup
on_error() {
    local status=$1
    printf '\nerror: module %s failed (exit %s)\n' "$CURRENT_MODULE" "$status" >&2
    printf 'Fix the step above, then re-run: ./install.sh --only %s\n' \
        "$CURRENT_MODULE" >&2
}
trap 'on_error "$?"' ERR

WORK_DIR=$(mktemp -d) || die "could not create a temporary directory"
cleanup() { rm -rf -- "$WORK_DIR"; }
trap cleanup EXIT

for f in "$DOTFILES_DIR"/install/*.sh; do
    if [ "$(basename -- "$f")" = "lib.sh" ]; then
        continue
    fi
    # shellcheck source=/dev/null
    . "$f"
done

detect_distro

printf 'dotfiles installer\n'
printf '  distro:  %s (%s)\n' "$DISTRO_PRETTY" "$DISTRO_ARCH"
printf '  repo:    %s\n' "$DOTFILES_DIR"
printf '  modules: %s\n' "${SELECTED[*]}"
if [ "$DRY_RUN" = 1 ]; then
    printf '  mode:    dry run, no changes are made\n'
fi

# Installing dotfiles into /root by accident is never what we want; the script
# calls sudo itself for the system changes.
if [ "$(id -u)" -eq 0 ] && [ "${HOME:-}" = /root ]; then
    die "run this as your user account, not as root (the script calls sudo when needed)"
fi

if [ "$DRY_RUN" = 0 ] && [ "$(id -u)" -ne 0 ]; then
    if ! have sudo; then
        die "sudo is not installed. As root, run:
  apt-get install -y sudo && usermod -aG sudo $TARGET_USER
then log out and back in, and re-run this script."
    fi
    if ! sudo -v; then
        die "sudo authentication failed. If $TARGET_USER is not a sudoer, as root run:
  apt-get install -y sudo && usermod -aG sudo $TARGET_USER
then log out and back in, and re-run this script."
    fi
fi

for m in "${SELECTED[@]}"; do
    CURRENT_MODULE=$m
    log "[$m] $(module_description "$m")"
    if ! declare -F "module_$m" >/dev/null; then
        die "install/$m.sh does not define module_$m()"
    fi
    "module_$m"
    # Modules can take a while (full-upgrade, drivers); refresh the sudo
    # timestamp so the next one does not stop on a password prompt.
    if [ "$DRY_RUN" = 0 ] && [ "$(id -u)" -ne 0 ]; then
        sudo -n true 2>/dev/null || sudo -v
    fi
done

printf '\nDone. Modules that ran: %s\n' "${SELECTED[*]}"
if [ "$DRY_RUN" = 1 ]; then
    printf 'That was a dry run: nothing was changed.\n'
fi
