#!/usr/bin/env bash
#
# Module: helium
# Helium Browser from the vendor repository (helium-bin).

HELIUM_KEYRING=/usr/share/keyrings/helium.gpg
HELIUM_SOURCE=/etc/apt/sources.list.d/helium.sources

module_helium() {
    install_keyring \
        https://raw.githubusercontent.com/imputnet/helium-linux/main/pubkey.asc \
        "$HELIUM_KEYRING" dearmor

    write_apt_source "$HELIUM_SOURCE" "Types: deb
URIs: https://pkg.helium.computer/deb
Suites: stable
Components: main
Architectures: $DISTRO_ARCH
Signed-By: $HELIUM_KEYRING"

    remove_apt_source /etc/apt/sources.list.d/helium.list
    apt_install helium-bin
}
