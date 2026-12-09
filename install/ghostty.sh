#!/usr/bin/env bash
#
# Module: ghostty
# Ghostty is not in the Debian/Ubuntu archives yet, but ghostty-ubuntu
# publishes a .deb for every supported release (trixie, noble, ...). Their
# installer detects the distro and runs `apt-get install ./ghostty_*.deb`, so
# the package stays under apt control (upgrades, removal).

GHOSTTY_INSTALLER=https://raw.githubusercontent.com/mkasberg/ghostty-ubuntu/HEAD/install.sh

module_ghostty() {
    if have ghostty; then
        info "ghostty is already installed ($(ghostty --version 2>/dev/null | head -n1))"
        return 0
    fi

    if [ "$DRY_RUN" = 1 ]; then
        info "would install ghostty using $GHOSTTY_INSTALLER"
        return 0
    fi

    local tmp
    tmp=$(work_dir ghostty)
    log "installing ghostty for $DISTRO_ID/$DISTRO_CODENAME"
    curl -fsSL -o "$tmp/install.sh" "$GHOSTTY_INSTALLER" \
        || die "could not download the ghostty installer"
    (cd "$tmp" && bash install.sh) || die "ghostty installation failed"
    have ghostty || die "ghostty was installed but is not on PATH"
    info "installed $(ghostty --version 2>/dev/null | head -n1)"
}
