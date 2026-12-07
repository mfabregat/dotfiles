#!/usr/bin/env bash
#
# Module: tailscale
# Tailscale from their stable apt repository. Authentication is a manual step
# (`sudo tailscale up`), because it needs a browser.

TAILSCALE_KEYRING=/usr/share/keyrings/tailscale-archive-keyring.gpg
TAILSCALE_SOURCE=/etc/apt/sources.list.d/tailscale.sources

module_tailscale() {
    install_keyring \
        "https://pkgs.tailscale.com/stable/$DISTRO_ID/$DISTRO_CODENAME.noarmor.gpg" \
        "$TAILSCALE_KEYRING"

    write_apt_source "$TAILSCALE_SOURCE" "Types: deb
URIs: https://pkgs.tailscale.com/stable/$DISTRO_ID
Suites: $DISTRO_CODENAME
Components: main
Architectures: $DISTRO_ARCH
Signed-By: $TAILSCALE_KEYRING"

    remove_apt_source /etc/apt/sources.list.d/tailscale.list
    apt_install tailscale
}
