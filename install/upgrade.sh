#!/usr/bin/env bash
#
# Module: upgrade
# Bring the base system up to date before installing anything else. Running
# this first means third-party packages get installed against current libs.

module_upgrade() {
    apt_update

    log "apt-get full-upgrade"
    run "${SUDO[@]}" env DEBIAN_FRONTEND=noninteractive \
        apt-get -y \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        full-upgrade

    if [ -f /var/run/reboot-required ]; then
        info "a reboot is required (see the final checklist)"
    fi
}
