#!/usr/bin/env bash
#
# Module: agents
# AI tooling: pi (installed with its managed installer), herdr (release
# binary), the herdr -> pi integration, and the Auto Title plugin.
#
# Runs after: dotfiles, so the herdr integration lands in
# ~/.pi/agent/extensions/, which is a symlink into this repo and therefore
# tracked on purpose.

PI_INSTALLER=https://pi.dev/install.sh
HERDR_INSTALLER=https://herdr.dev/install.sh
HERDR_PLUGIN=kryptamine/herdr-auto-title

module_agents() {
    install_pi
    install_herdr
    install_herdr_pi_integration
    install_herdr_plugins
    warn_pi_path
}

install_pi() {
    if have pi; then
        info "pi is already installed ($(pi --version 2>/dev/null | head -n1))"
        return 0
    fi
    run_remote_installer pi "$PI_INSTALLER"
    if [ "$DRY_RUN" = 0 ] && ! have pi; then
        die "the pi installer finished but pi is not on PATH"
    fi
}

install_herdr() {
    if have herdr; then
        info "herdr is already installed ($(herdr --version 2>/dev/null | head -n1))"
        return 0
    fi
    run_remote_installer herdr "$HERDR_INSTALLER"
    if [ "$DRY_RUN" = 0 ] && ! have herdr; then
        die "the herdr installer finished but herdr is not on PATH"
    fi
}

# Remote installers are downloaded and run here (never `curl | sh`) so a
# partial download cannot execute. `setsid` detaches the child from the
# controlling terminal: pi's installer otherwise offers to start the TUI
# halfway through the run, which is not what we want in an unattended script.
run_remote_installer() {
    local name=$1 url=$2 tmp
    if [ "$DRY_RUN" = 1 ]; then
        info "would install $name using $url"
        return 0
    fi
    tmp=$(work_dir "$name")
    log "installing $name"
    curl -fsSL -o "$tmp/install.sh" "$url" \
        || die "could not download the $name installer"
    (cd "$tmp" && setsid sh install.sh) || die "$name installer failed"
}

install_herdr_pi_integration() {
    if ! have herdr; then
        if [ "$DRY_RUN" = 1 ]; then
            info "would install herdr, then run: herdr integration install pi"
        else
            warn "herdr is missing; skipping the pi integration"
        fi
        return 0
    fi

    local status
    status=$(herdr integration status 2>/dev/null || true)
    case "$status" in
    *"pi: current"*)
        info "herdr pi integration already current"
        return 0
        ;;
    esac

    if [ "$DRY_RUN" = 1 ]; then
        info "would run: herdr integration install pi"
        return 0
    fi

    if [ ! -d "$HOME/.pi/agent/extensions" ]; then
        warn "$HOME/.pi/agent/extensions is missing; run --only dotfiles first"
        return 0
    fi

    log "herdr integration install pi"
    herdr integration install pi || die "herdr integration install pi failed"
}

install_herdr_plugins() {
    if ! have herdr; then
        if [ "$DRY_RUN" = 1 ]; then
            info "would install the herdr plugin $HERDR_PLUGIN (if missing)"
        fi
        return 0
    fi

    local plugins
    plugins=$(herdr plugin list 2>/dev/null || true)
    case "$plugins" in
    *herdr.auto-title*)
        info "herdr plugin already installed: Auto Title"
        return 0
        ;;
    esac

    if [ "$DRY_RUN" = 1 ]; then
        info "would install the herdr plugin $HERDR_PLUGIN (if missing)"
        return 0
    fi

    log "herdr plugin install $HERDR_PLUGIN --ref stable"
    herdr plugin install -y "$HERDR_PLUGIN" --ref stable \
        || warn "could not install the herdr Auto Title plugin"
}

# The repo's bashrc puts ~/.pi/agent/bin on PATH; warn when an install ran
# before dotfiles and the shell config does not have it yet.
warn_pi_path() {
    if [ -f "$HOME/.bashrc" ] && grep -q '\.pi/agent/bin' "$HOME/.bashrc"; then
        return 0
    fi
    warn "$HOME/.bashrc does not add ~/.pi/agent/bin to PATH yet (run --only dotfiles)"
}
