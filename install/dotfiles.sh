#!/usr/bin/env bash
#
# Module: dotfiles
# Stow every package tracked in this repo. `helium` is deliberately excluded:
# it holds a Chromium profile snapshot that the browser rewrites, so linking
# it would fight the browser (see README).
#
# Existing non-symlink files are moved to ~/.dotfiles-backup-<timestamp>/ so a
# fresh Debian home (which already ships ~/.bashrc) installs without manual
# cleanup. Files that are byte-identical to the repo copy are simply replaced.

STOW_PACKAGES=(bash code ghostty git gnome herdr pi spotify xdg)
BACKUP_DIR=$HOME/.dotfiles-backup-$(date +%Y%m%d-%H%M%S)
BACKUPS_MADE=0

module_dotfiles() {
    have stow || die "stow not found; run --only base first"
    [ -d "$DOTFILES_DIR" ] || die "missing dotfiles directory: $DOTFILES_DIR"

    local pkg
    for pkg in "${STOW_PACKAGES[@]}"; do
        if [ ! -d "$DOTFILES_DIR/$pkg" ]; then
            die "stow package not found: $DOTFILES_DIR/$pkg"
        fi
        stow_package "$pkg"
    done

    if [ "$BACKUPS_MADE" = 1 ]; then
        info "pre-existing files were moved to $BACKUP_DIR"
    fi
}

stow_package() {
    local pkg=$1 output conflicts=() conflict target source
    if ! output=$(stow --simulate --verbose=1 --dir "$DOTFILES_DIR" \
        --target "$HOME" "$pkg" 2>&1); then
        mapfile -t conflicts < <(
            printf '%s\n' "$output" |
                sed -n 's/.*over existing target \(.*\) since .*/\1/p'
        )
        if [ "${#conflicts[@]}" -eq 0 ]; then
            printf '%s\n' "$output" >&2
            die "stow simulation failed for package '$pkg'"
        fi

        for conflict in "${conflicts[@]}"; do
            target=$HOME/$conflict
            source=$DOTFILES_DIR/$pkg/$conflict
            if [ -f "$target" ] && [ ! -L "$target" ] && [ -f "$source" ] &&
                cmp -s "$target" "$source"; then
                info "replacing identical file with a symlink: $conflict"
                run rm -f -- "$target"
            else
                backup_target "$target"
            fi
        done
    fi

    log "stow $pkg"
    if ! run stow --restow --dir "$DOTFILES_DIR" --target "$HOME" "$pkg"; then
        die "stow failed for '$pkg'; inspect with:
  stow --simulate --verbose=2 --dir $DOTFILES_DIR --target $HOME $pkg"
    fi
}

backup_target() {
    local target=$1 relative dest
    relative=${target#"$HOME"/}
    dest=$BACKUP_DIR/$relative
    log "backing up ~/$relative -> $dest"
    run mkdir -p -- "$(dirname -- "$dest")"
    run mv -- "$target" "$dest"
    BACKUPS_MADE=1
}
