#!/usr/bin/env bash
#
# Module: flatpak
# Flathub plus the apps listed in install/flatpak-apps.txt. Installed system-wide so
# the list works for every user; the per-app override for Spotify is a user
# override and is stowed separately (package: spotify).

FLATPAK_APPS_FILE=$DOTFILES_DIR/install/flatpak-apps.txt

module_flatpak() {
    apt_install flatpak

    [ -f "$FLATPAK_APPS_FILE" ] || die "missing $FLATPAK_APPS_FILE"
    run "${SUDO[@]}" flatpak remote-add --system --if-not-exists flathub \
        https://dl.flathub.org/repo/flathub.flatpakrepo

    local apps=() missing=() app
    mapfile -t apps < <(grep -vE '^[[:space:]]*(#|$)' "$FLATPAK_APPS_FILE")

    for app in "${apps[@]}"; do
        if flatpak info "$app" >/dev/null 2>&1; then
            info "flatpak installed: $app"
        else
            missing+=("$app")
        fi
    done

    if [ "${#missing[@]}" -eq 0 ]; then
        return 0
    fi
    log "flatpak install: ${missing[*]}"
    run "${SUDO[@]}" flatpak install --system --noninteractive -y flathub "${missing[@]}"
}
