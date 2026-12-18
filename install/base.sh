#!/usr/bin/env bash
#
# Module: base
# Packages the rest of the installer (and the dotfiles themselves) rely on,
# the fdfind -> fd compatibility link, and the system locale.
#
# Locale can be overridden without editing this file:
#   DOTFILES_LOCALE_LANG=en_GB.UTF-8 ./install.sh --only base

BASE_PACKAGES=(
    ca-certificates
    curl
    gnupg
    git
    stow
    locales
    openssh-client
    flatpak
    wl-clipboard
    ripgrep
    fd-find
    unzip
    jq
    xz-utils
    pciutils
    fontconfig
    dconf-cli
    btop
    tmux
    # make + g++ + libc headers: node-gyp compiles native Node modules from
    # source (node-pty when building hermes desktop, and any future one).
    build-essential
)

LOCALE_LANG=${DOTFILES_LOCALE_LANG:-es_ES.UTF-8}
LOCALE_LC_MESSAGES=${DOTFILES_LOCALE_LC_MESSAGES:-en_US.UTF-8}

module_base() {
    apt_install "${BASE_PACKAGES[@]}"
    link_fd
    ensure_locale "$LOCALE_LANG"
    ensure_locale "$LOCALE_LC_MESSAGES"
    set_system_locale
}

# Debian/Ubuntu ship the binary as fdfind; several tools (and habits) expect
# `fd`, so link it into ~/.local/bin, which is already on PATH.
link_fd() {
    local target=$HOME/.local/bin/fd source
    source=$(command -v fdfind || true)
    if [ -z "$source" ]; then
        if have fd; then
            info "fd is already available: $(command -v fd)"
            return 0
        fi
        # --dry-run: the package is not installed yet, but this is where it lands.
        source=/usr/bin/fdfind
        if [ "$DRY_RUN" = 0 ]; then
            warn "fdfind not found; skipping the fd link"
            return 0
        fi
    fi
    if [ -L "$target" ] && [ "$(readlink -- "$target")" = "$source" ]; then
        info "$target already points at $source"
        return 0
    fi
    run mkdir -p "$HOME/.local/bin"
    run ln -sfn "$source" "$target"
    info "linked $target -> $source"
}

# locale -a prints names like es_ES.utf8 (codeset lowercased, no dash).
locale_available() {
    local wanted normalized available
    wanted=$1
    normalized=$(printf '%s' "$wanted" | tr '[:upper:]' '[:lower:]' | sed 's/utf-8/utf8/')
    available=$(locale -a 2>/dev/null | tr '[:upper:]' '[:lower:]' | sed 's/utf-8/utf8/')
    case $'\n'"$available"$'\n' in
    *$'\n'"$normalized"$'\n'*) return 0 ;;
    *) return 1 ;;
    esac
}

ensure_locale() {
    local loc=$1
    if locale_available "$loc"; then
        info "locale present: $loc"
        return 0
    fi

    log "generating locale: $loc"
    if [ "$DRY_RUN" = 1 ]; then
        info "would uncomment '$loc UTF-8' in /etc/locale.gen and run locale-gen"
        return 0
    fi

    if grep -qE "^#?[[:space:]]*${loc}[[:space:]]+UTF-8" /etc/locale.gen; then
        "${SUDO[@]}" sed -i -E \
            "s|^#[[:space:]]*(${loc}[[:space:]]+UTF-8.*)$|\1|" /etc/locale.gen
        "${SUDO[@]}" locale-gen
    else
        # Not listed in locale.gen (e.g. a variant someone added later).
        warn "$loc is not in /etc/locale.gen; generating it with localedef"
        "${SUDO[@]}" localedef -i "${loc%%.*}" -f UTF-8 "$loc"
    fi
}

# Persist LANG/LC_MESSAGES for GUI sessions and TTYs, without the interactive
# dpkg-reconfigure locales. localectl needs a running systemd; update-locale is
# the fallback (containers, rescue shells, WSL).
set_system_locale() {
    log "setting system locale: LANG=$LOCALE_LANG LC_MESSAGES=$LOCALE_LC_MESSAGES"
    if have localectl && run "${SUDO[@]}" localectl set-locale \
        "LANG=$LOCALE_LANG" "LC_MESSAGES=$LOCALE_LC_MESSAGES"; then
        return 0
    fi
    # update-locale lives in /usr/sbin, which is not on a regular user's PATH.
    if [ -x /usr/sbin/update-locale ] || have update-locale; then
        warn "localectl failed (no systemd session?); falling back to update-locale"
        run "${SUDO[@]}" update-locale \
            "LANG=$LOCALE_LANG" "LC_MESSAGES=$LOCALE_LC_MESSAGES"
        return 0
    fi
    if [ "$DRY_RUN" = 1 ]; then
        # `locales` is installed by this module, so update-locale will exist.
        run "${SUDO[@]}" update-locale \
            "LANG=$LOCALE_LANG" "LC_MESSAGES=$LOCALE_LC_MESSAGES"
        return 0
    fi
    die "neither localectl nor update-locale is available; cannot set the locale"
}
