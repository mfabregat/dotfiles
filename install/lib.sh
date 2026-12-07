#!/usr/bin/env bash
#
# Shared helpers for install/*.sh. Sourced by install.sh; never executed on its
# own.
#
# Everything here must work in two modes:
#   - normal: commands are executed
#   - --dry-run: mutating commands are printed, read-only checks still run

: "${DOTFILES_DIR:?DOTFILES_DIR must be set before sourcing install/lib.sh}"
DRY_RUN=${DRY_RUN:-0}
WORK_DIR=${WORK_DIR:-}

# apt-get update is expensive; remember whether it already ran in this script.
APT_UPDATED=0

# The account the dotfiles belong to. $USER is not set in every context
# (docker exec, cron), so ask the system.
TARGET_USER=$(id -un)

# Non-root by default; arrays expand to nothing when empty (bash >= 4.4).
if [ "$(id -u)" -eq 0 ]; then
    SUDO=()
else
    SUDO=(sudo)
fi

log() { printf '\n==> %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

# run CMD...: execute, or print when --dry-run is active.
run() {
    if [ "$DRY_RUN" = 1 ]; then
        printf '+'
        printf ' %q' "$@"
        printf '\n'
        return 0
    fi
    "$@"
}

have() { command -v "$1" >/dev/null 2>&1; }

apt_has() {
    local status
    status=$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null || true)
    case "$status" in
    *"install ok installed"*) return 0 ;;
    *) return 1 ;;
    esac
}

# Path below WORK_DIR, created on demand. Callers capture the output:
#   tmp=$(work_dir helium)
work_dir() {
    local name=$1
    [ -n "$WORK_DIR" ] || die "WORK_DIR is not set"
    mkdir -p -- "$WORK_DIR/$name" || die "could not create $WORK_DIR/$name"
    printf '%s\n' "$WORK_DIR/$name"
}

# Force the next apt_install to run apt-get update (after adding a repo).
apt_invalidate() { APT_UPDATED=0; }

apt_update() {
    if [ "$APT_UPDATED" = 1 ]; then
        return 0
    fi
    log "apt-get update"
    run "${SUDO[@]}" env DEBIAN_FRONTEND=noninteractive apt-get update
    APT_UPDATED=1
}

apt_install() {
    local pkg missing=()
    for pkg in "$@"; do
        if ! apt_has "$pkg"; then
            missing+=("$pkg")
        fi
    done
    if [ "${#missing[@]}" -eq 0 ]; then
        info "already installed: $*"
        return 0
    fi
    apt_update
    log "apt-get install: ${missing[*]}"
    # Recommendations are kept: flatpak, code and helium all rely on them for
    # portals/fonts/vulkan on a minimal desktop install.
    run "${SUDO[@]}" env DEBIAN_FRONTEND=noninteractive \
        apt-get install -y "${missing[@]}"
}

# install_keyring URL DEST [dearmor]
# Skips when DEST already exists. "dearmor" converts an ASCII-armored key into
# the binary keyring apt expects for .gpg files.
install_keyring() {
    local url=$1 dest=$2 mode=${3:-} tmp tmp_key
    if [ -s "$dest" ]; then
        info "keyring present: $dest"
        return 0
    fi
    log "installing keyring: $dest"
    if [ "$DRY_RUN" = 1 ]; then
        info "would download: $url"
        return 0
    fi
    tmp=$(work_dir keys)
    curl -fsSL -o "$tmp/key" "$url" || die "could not download $url"
    if [ "$mode" = dearmor ]; then
        gpg --batch --yes --dearmor <"$tmp/key" >"$tmp/key.gpg" \
            || die "could not dearmor $url"
        tmp_key="$tmp/key.gpg"
    else
        tmp_key="$tmp/key"
    fi
    "${SUDO[@]}" install -D -m 0644 "$tmp_key" "$dest"
    rm -f -- "$tmp/key" "$tmp/key.gpg"
    APT_UPDATED=0
}

# write_apt_source PATH CONTENT
# Writes only when the content differs, so re-runs are a no-op.
write_apt_source() {
    local path=$1 content=$2
    if [ -f "$path" ] && [ "$(cat -- "$path")" = "$content" ]; then
        info "source up to date: $path"
        return 0
    fi
    log "writing $path"
    if [ "$DRY_RUN" = 1 ]; then
        printf '%s\n' "$content" | sed 's/^/    /'
        return 0
    fi
    printf '%s\n' "$content" | "${SUDO[@]}" tee "$path" >/dev/null
    APT_UPDATED=0
}

# write_system_file PATH CONTENT: same idempotent write for non-apt files.
write_system_file() {
    local path=$1 content=$2
    if [ -f "$path" ] && [ "$(cat -- "$path")" = "$content" ]; then
        info "up to date: $path"
        return 0
    fi
    log "writing $path"
    if [ "$DRY_RUN" = 1 ]; then
        printf '%s\n' "$content" | sed 's/^/    /'
        return 0
    fi
    printf '%s\n' "$content" | "${SUDO[@]}" tee "$path" >/dev/null
}

# remove_apt_source PATH: retire a legacy .list/.sources file that has been
# replaced by the deb822 version written by a module.
remove_apt_source() {
    local path=$1
    if [ ! -e "$path" ] && [ ! -L "$path" ]; then
        return 0
    fi
    log "removing obsolete apt source: $path"
    run "${SUDO[@]}" rm -f -- "$path"
    APT_UPDATED=0
}

add_user_to_group() {
    local group=$1 groups
    groups=$(id -nG "$TARGET_USER" 2>/dev/null || true)
    case " $groups " in
    *" $group "*)
        info "user $TARGET_USER is already in group $group"
        return 0
        ;;
    esac
    run "${SUDO[@]}" usermod -aG "$group" "$TARGET_USER"
    info "added $TARGET_USER to group $group (takes effect after a new login)"
}

# DOTFILES_GPU=1/0 forces the detection on/off: containers and VMs can expose
# the host's PCI devices, and a machine may be used without its dGPU on purpose.
nvidia_gpu_present() {
    local pci
    case "${DOTFILES_GPU:-auto}" in
    1 | yes | true | on)
        return 0
        ;;
    0 | no | false | off)
        return 1
        ;;
    esac
    if [ -z "${NVIDIA_GPU:-}" ]; then
        NVIDIA_GPU=no
        pci=$(lspci 2>/dev/null || true)
        if [[ ${pci,,} =~ (vga|3d|display).*nvidia ]]; then
            NVIDIA_GPU=yes
        fi
    fi
    [ "$NVIDIA_GPU" = yes ]
}

# True when MODULE was selected for this run (see install.sh).
module_selected() {
    local m
    for m in "${SELECTED[@]}"; do
        if [ "$m" = "$1" ]; then
            return 0
        fi
    done
    return 1
}

detect_distro() {
    # OS_RELEASE_FILE exists so the distro mapping can be tested without an
    # Ubuntu machine.
    local os_release=${OS_RELEASE_FILE:-/etc/os-release}
    [ -r "$os_release" ] || die "$os_release not found; cannot detect the distribution"
    # shellcheck disable=SC1090,SC1091
    . "$os_release"

    DISTRO_ID=${ID:-}
    DISTRO_VERSION=${VERSION_ID:-}
    DISTRO_CODENAME=${VERSION_CODENAME:-}
    DISTRO_PRETTY=${PRETTY_NAME:-${ID:-unknown}}
    DISTRO_ARCH=$(dpkg --print-architecture) || die "dpkg --print-architecture failed"

    case "$DISTRO_ID" in
    debian | ubuntu) ;;
    *) die "unsupported distribution: $DISTRO_PRETTY (expected Debian or Ubuntu)" ;;
    esac

    [ -n "$DISTRO_VERSION" ] || die "could not read VERSION_ID from /etc/os-release"
    [ -n "$DISTRO_CODENAME" ] || die "could not read VERSION_CODENAME from /etc/os-release"

    DISTRO_MAJOR=${DISTRO_VERSION%%.*}
    DISTRO_VERSION_NODOT=${DISTRO_VERSION//./}
}

# Repository names used by third-party vendors.
cuda_repo_name() {
    case "$DISTRO_ID" in
    debian) printf 'debian%s' "$DISTRO_MAJOR" ;;
    ubuntu) printf 'ubuntu%s' "$DISTRO_VERSION_NODOT" ;;
    *) die "no CUDA repository mapping for $DISTRO_ID" ;;
    esac
}

kernel_headers_package() {
    case "$DISTRO_ID" in
    debian) printf 'linux-headers-%s' "$DISTRO_ARCH" ;;
    ubuntu) printf 'linux-headers-%s' "$(uname -r)" ;;
    *) die "no kernel headers mapping for $DISTRO_ID" ;;
    esac
}
