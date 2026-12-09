#!/usr/bin/env bash
#
# Module: fonts
# The ghostty config asks for "JetBrainsMono Nerd Font Mono"; Noto Nerd Fonts
# add the wider symbol coverage used by other terminals/editors on this
# machine. Override the set with DOTFILES_NERD_FONTS="JetBrainsMono".

NERD_FONTS=${DOTFILES_NERD_FONTS:-"JetBrainsMono Noto"}

module_fonts() {
    local dir=$HOME/.local/share/fonts family changed=0
    apt_install fontconfig xz-utils
    run mkdir -p "$dir"

    for family in $NERD_FONTS; do
        if install_nerd_font "$family" "$dir"; then
            changed=1
        fi
    done

    if [ "$changed" = 1 ]; then
        run fc-cache -f "$dir"
    fi
}

# Returns 0 when something was installed, 1 when it was already there.
install_nerd_font() {
    local family=$1 dir=$2 tmp
    local marker=$dir/.nerd-fonts-$family
    if [ -f "$marker" ]; then
        info "$family Nerd Font already installed"
        return 1
    fi
    # Adopt fonts installed by hand; the release assets all extract to
    # <Family>*NerdFont*.ttf, which is enough to recognise them.
    if compgen -G "$dir/$family*NerdFont*.ttf" >/dev/null; then
        info "$family Nerd Font already present; recording it"
        if [ "$DRY_RUN" = 0 ]; then
            printf 'pre-existing files in %s\n' "$dir" >"$marker"
        fi
        return 1
    fi
    if [ "$DRY_RUN" = 1 ]; then
        info "would download the $family Nerd Font release asset"
        return 1
    fi

    log "installing $family Nerd Font"
    tmp=$(work_dir fonts)
    curl -fsSL -o "$tmp/$family.tar.xz" \
        "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/$family.tar.xz" \
        || die "could not download the $family Nerd Font"
    tar -xJf "$tmp/$family.tar.xz" -C "$dir" || die "could not extract $family"
    rm -f -- "$tmp/$family.tar.xz"
    printf 'installed from %s\n' \
        "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/$family.tar.xz" \
        >"$marker"
    return 0
}
