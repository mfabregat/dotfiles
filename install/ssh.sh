#!/usr/bin/env bash
#
# Module: ssh
# Create the ed25519 key used for GitHub if it does not exist yet. The key is
# unencrypted so the installer can run unattended; add a passphrase later with
# `ssh-keygen -p -f ~/.ssh/id_ed25519` if you want one.
#
# The public key still has to be uploaded to GitHub by hand: nothing in this
# repo can authenticate as you.

SSH_KEY=$HOME/.ssh/id_ed25519

module_ssh() {
    if [ -f "$SSH_KEY" ]; then
        info "SSH key already present: $SSH_KEY"
        return 0
    fi

    log "creating an ed25519 SSH key with comment $(hostname)"
    run mkdir -p "$HOME/.ssh"
    run chmod 700 "$HOME/.ssh"
    run ssh-keygen -t ed25519 -N "" -C "$(hostname)" -f "$SSH_KEY"
    info "created $SSH_KEY.pub"
}
 