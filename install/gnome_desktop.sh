#!/usr/bin/env bash
#
# Module: gnome_desktop
# GNOME Shell extensions pinned in install/gnome-extensions.txt, then the dconf dump
# applied with ./gnome.sh load (which backs up the live settings first).
#
# Extensions have to exist before the load, because gnome.sh filters
# enabled-extensions down to what is installed on this machine.

GNOME_EXT_DIR=$HOME/.local/share/gnome-shell/extensions
GNOME_EXT_FILE=$DOTFILES_DIR/install/gnome-extensions.txt

module_gnome_desktop() {
    apt_install unzip dconf-cli
    install_gnome_extensions
    load_gnome_settings
}

install_gnome_extensions() {
    [ -f "$GNOME_EXT_FILE" ] || die "missing $GNOME_EXT_FILE"

    local uuid tag dest current
    while read -r uuid tag; do
        case "$uuid" in
        '' | '#'*) continue ;;
        esac
        if [ -z "$tag" ]; then
            warn "install/gnome-extensions.txt: no version_tag for $uuid"
            continue
        fi

        dest=$GNOME_EXT_DIR/$uuid
        current=
        if [ -f "$dest/.version-tag" ]; then
            current=$(cat -- "$dest/.version-tag")
        fi

        if [ "$current" = "$tag" ] && [ -f "$dest/metadata.json" ]; then
            info "extension up to date: $uuid ($tag)"
            continue
        fi

        # Installed by hand (no .version-tag): adopt it instead of replacing
        # the directory on every run. Delete the marker to force a reinstall.
        if [ -z "$current" ] && [ -f "$dest/metadata.json" ]; then
            info "adopting existing extension: $uuid (pin $tag)"
            if [ "$DRY_RUN" = 0 ]; then
                printf '%s\n' "$tag" >"$dest/.version-tag"
            fi
            continue
        fi

        install_gnome_extension "$uuid" "$tag" "$dest"
    done <"$GNOME_EXT_FILE"
}

# `gnome-extensions install` rejects extensions.gnome.org zips ("Can't
# recursively copy directory"), so unzip them into place by hand.
install_gnome_extension() {
    local uuid=$1 tag=$2 dest=$3 url tmp
    url="https://extensions.gnome.org/download-extension/$uuid.shell-extension.zip?version_tag=$tag"
    log "installing GNOME extension: $uuid ($tag)"

    if [ "$DRY_RUN" = 1 ]; then
        info "would download $url into $dest"
        return 0
    fi

    tmp=$(work_dir gnome-extensions)
    curl -fsSL -o "$tmp/ext.zip" "$url" || die "could not download $uuid"
    rm -rf -- "$dest"
    mkdir -p -- "$dest"
    unzip -q "$tmp/ext.zip" -d "$dest" || die "could not unzip $uuid"
    rm -f -- "$tmp/ext.zip"
    printf '%s\n' "$tag" >"$dest/.version-tag"
}

load_gnome_settings() {
    local script=$DOTFILES_DIR/gnome.sh
    [ -x "$script" ] || die "missing executable $script"

    if ! have dconf; then
        warn "dconf is missing; skipping the GNOME settings load"
        return 0
    fi
    # dconf dump can read the user database file without a bus, but load needs
    # the dconf service, so check for an actual graphical session.
    if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] &&
        [ -z "${DISPLAY:-}" ]; then
        warn "no graphical session detected; skipping the GNOME settings load"
        info "later, from a GNOME session: $script load"
        return 0
    fi

    log "loading GNOME settings (gnome/.config/dconf/gnome-settings.ini)"
    run "$script" load
}
