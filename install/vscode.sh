#!/usr/bin/env bash
#
# Module: vscode
# VS Code from Microsoft's apt repository (deb822, replacing the old "download
# the .deb by hand" step).

VSCODE_KEYRING=/usr/share/keyrings/microsoft.gpg
VSCODE_SOURCE=/etc/apt/sources.list.d/vscode.sources

module_vscode() {
    install_keyring https://packages.microsoft.com/keys/microsoft.asc \
        "$VSCODE_KEYRING" dearmor

    write_apt_source "$VSCODE_SOURCE" "Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: $DISTRO_ARCH
Signed-By: $VSCODE_KEYRING"

    remove_apt_source /etc/apt/sources.list.d/vscode.list
    apt_install code
}
