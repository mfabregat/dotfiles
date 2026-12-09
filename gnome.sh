#!/usr/bin/env bash
#
# Sync GNOME settings between the live session and a plain-text dconf dump.
#
# dconf stores settings in a binary database (~/.config/dconf/user), so it
# cannot be symlinked with stow. This script keeps /org/gnome/ in a readable
# .ini file that can be committed and restored on another machine.
#
set -euo pipefail

PROG="$(basename -- "${BASH_SOURCE[0]}")"
DOTFILES_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_FILE="$DOTFILES_DIR/gnome/.config/dconf/gnome-settings.ini"
CONFIG_FILE="${GNOME_SETTINGS_FILE:-$DEFAULT_FILE}"
DCONF_PATH="${GNOME_DCONF_PATH:-/org/gnome/}"
BACKUP_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/gnome/backups"
KEEP_BACKUPS="${GNOME_KEEP_BACKUPS:-10}"
case "$KEEP_BACKUPS" in
    ''|*[!0-9]*) KEEP_BACKUPS=10 ;;
esac

log() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
Usage: $PROG <command> [options] [FILE]

Commands:
  save [--raw] [FILE]            Save live settings to FILE
  load [--dry-run] [FILE]        Apply FILE to the live session
  diff [FILE]                    Compare FILE with the live session
  help                           Show this help

Options:
  --raw        Keep extensions that are not installed on this machine
  --dry-run    Show what load would change, without applying it
  --no-backup  Do not back up the current settings before load
  -h, --help   Show this help

Environment:
  GNOME_SETTINGS_FILE  Override the settings file
  GNOME_DCONF_PATH     dconf path to sync (default: $DCONF_PATH)
  GNOME_KEEP_BACKUPS   Number of backups to keep (default: $KEEP_BACKUPS)

FILE defaults to $DEFAULT_FILE

save is portable by default: enabled/disabled extension lists are filtered to
the extensions installed on this machine, so an Ubuntu config does not try to
load extensions that Debian does not have. Use --raw to save the exact list.

Before load, the current settings are written to:
  $BACKUP_DIR
Restore a backup with: $PROG load <backup-file>
EOF
}

require_dconf() {
    command -v dconf >/dev/null 2>&1 || die "dconf not found (install dconf-cli)"
}

# Filter extension UUIDs out of a dconf dump. Reads stdin, writes stdout.
# Keeps the live extension order; drops UUIDs not reported by gnome-extensions.
filter_installed_extensions() {
    local installed
    if ! command -v gnome-extensions >/dev/null 2>&1; then
        cat
        return 0
    fi
    installed="$(gnome-extensions list 2>/dev/null || true)"
    if [ -z "$installed" ]; then
        cat
        return 0
    fi

    awk -v installed="$installed" '
        BEGIN {
            n = split(installed, a, "\n")
            for (i = 1; i <= n; i++)
                if (a[i] != "")
                    ok[a[i]] = 1
            q = sprintf("%c", 39)
        }
        /^\[/ { section = $0 }
        section == "[shell]" && /^(enabled|disabled)-extensions=/ {
            key = substr($0, 1, index($0, "=") - 1)
            value = substr($0, index($0, "=") + 1)
            prefix = ""
            if (value ~ /^@as /) {
                prefix = "@as "
                value = substr(value, 5)
            }
            out = ""
            rest = value
            while (match(rest, q "[^" q "]+" q)) {
                uuid = substr(rest, RSTART + 1, RLENGTH - 2)
                if (uuid in ok)
                    out = out (out == "" ? "" : ", ") q uuid q
                rest = substr(rest, RSTART + RLENGTH)
            }
            if (out == "")
                print key "=@as []"
            else
                print key "=" prefix "[" out "]"
            next
        }
        { print }
    '
}

dump_live() {
    if [ "$1" = "raw" ]; then
        dconf dump "$DCONF_PATH"
    else
        dconf dump "$DCONF_PATH" | filter_installed_extensions
    fi
}

# dconf values cannot interpolate $HOME, and this repo is shared between
# machines with different usernames: rewrite home-directory prefixes from the
# machine that saved the dump to this machine's $HOME before diffing/applying.
normalize_home_paths() {
    local escaped=${HOME//\\/\\\\}
    escaped=${escaped//&/\\&}
    escaped=${escaped//|/\\|}
    sed -E "s|/home/[A-Za-z0-9._-]+|$escaped|g"
}

save_settings() {
    local file="$1" mode="$2" tmp
    require_dconf
    mkdir -p -- "$(dirname -- "$file")"

    tmp="$(mktemp "${file}.XXXXXX")"
    if ! dump_live "$mode" > "$tmp"; then
        rm -f -- "$tmp"
        die "failed to read $DCONF_PATH"
    fi
    if [ ! -s "$tmp" ]; then
        rm -f -- "$tmp"
        die "dconf returned no settings; is a GNOME session running?"
    fi

    chmod 0644 -- "$tmp"
    mv -f -- "$tmp" "$file"
    log "Saved $DCONF_PATH to $file"
    if [ "$mode" != "raw" ]; then
        log "Filtered extension lists to extensions installed on this machine."
    fi
}

backup_current() {
    local backup
    mkdir -p -- "$BACKUP_DIR"
    backup="$(mktemp "$BACKUP_DIR/gnome-settings-$(date +%Y%m%d-%H%M%S).XXXXXX.ini")"

    if ! dconf dump "$DCONF_PATH" > "$backup"; then
        rm -f -- "$backup"
        return 1
    fi
    chmod 0600 -- "$backup"
    prune_backups
    printf '%s\n' "$backup"
}

prune_backups() {
    local old
    if [ "$KEEP_BACKUPS" -le 0 ] 2>/dev/null; then
        return 0
    fi
    while IFS= read -r old; do
        rm -f -- "$old"
    done < <(
        find "$BACKUP_DIR" -maxdepth 1 -type f -name 'gnome-settings-*.ini' \
            -printf '%T@ %p\n' 2>/dev/null \
            | sort -rn \
            | tail -n "+$((KEEP_BACKUPS + 1))" \
            | cut -d' ' -f2-
    )
}

diff_settings() {
    local file="$1" tmp tmp_saved
    require_dconf
    [ -f "$file" ] || die "settings file not found: $file"
    [ -s "$file" ] || die "settings file is empty: $file"

    tmp="$(mktemp)"
    tmp_saved="$(mktemp)"
    trap 'rm -f -- "${tmp:-}" "${tmp_saved:-}"' EXIT
    dump_live portable > "$tmp"
    normalize_home_paths < "$file" > "$tmp_saved"

    if diff -u --label "saved ($file)" --label "live ($DCONF_PATH)" "$tmp_saved" "$tmp"; then
        log "No differences."
    fi
    rm -f -- "$tmp" "$tmp_saved"
    trap - EXIT
}

# Print enabled extension UUIDs from a saved dconf dump.
config_enabled_extensions() {
    awk '
        BEGIN { q = sprintf("%c", 39) }
        /^\[/ { section = $0 }
        section == "[shell]" && /^enabled-extensions=/ {
            value = substr($0, index($0, "=") + 1)
            rest = value
            while (match(rest, q "[^" q "]+" q)) {
                print substr(rest, RSTART + 1, RLENGTH - 2)
                rest = substr(rest, RSTART + RLENGTH)
            }
        }
    ' "$1"
}

warn_missing_extensions() {
    local file="$1" installed uuid
    command -v gnome-extensions >/dev/null 2>&1 || return 0
    installed="$(gnome-extensions list 2>/dev/null || true)"

    while IFS= read -r uuid; do
        [ -n "$uuid" ] || continue
        if ! grep -qxF -- "$uuid" <<< "$installed"; then
            warn "extension not installed; GNOME will ignore it: $uuid"
        fi
    done < <(config_enabled_extensions "$file")
}

load_settings() {
    local file="$1" dry_run="$2" no_backup="$3" backup=""
    require_dconf
    [ -f "$file" ] || die "settings file not found: $file"
    [ -s "$file" ] || die "settings file is empty: $file"

    if [ "$dry_run" = "1" ]; then
        diff_settings "$file"
        return 0
    fi

    if [ "$no_backup" = "0" ]; then
        backup="$(backup_current)" || die "could not back up current settings"
        log "Backup: $backup"
    fi

    if ! normalize_home_paths < "$file" | dconf load "$DCONF_PATH"; then
        if [ -n "$backup" ]; then
            die "dconf load failed; restore with: $PROG load $backup"
        fi
        die "dconf load failed"
    fi

    warn_missing_extensions "$file"
    log "Loaded $file into $DCONF_PATH"
    log "Some settings (themes, extensions, shell) may need a logout to apply."
}

save_command() {
    local raw=0 file=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --raw) raw=1 ;;
            -h|--help) usage; exit 0 ;;
            --) shift; break ;;
            -*) die "unknown option: $1" ;;
            *)
                [ -z "$file" ] || die "too many arguments"
                file="$1"
                ;;
        esac
        shift
    done
    while [ "$#" -gt 0 ]; do
        [ -z "$file" ] || die "too many arguments"
        file="$1"
        shift
    done
    if [ "$raw" = "1" ]; then
        save_settings "${file:-$CONFIG_FILE}" raw
    else
        save_settings "${file:-$CONFIG_FILE}" portable
    fi
}

load_command() {
    local dry_run=0 no_backup=0 file=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --no-backup) no_backup=1 ;;
            -h|--help) usage; exit 0 ;;
            --) shift; break ;;
            -*) die "unknown option: $1" ;;
            *)
                [ -z "$file" ] || die "too many arguments"
                file="$1"
                ;;
        esac
        shift
    done
    while [ "$#" -gt 0 ]; do
        [ -z "$file" ] || die "too many arguments"
        file="$1"
        shift
    done
    load_settings "${file:-$CONFIG_FILE}" "$dry_run" "$no_backup"
}

diff_command() {
    local file=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            -h|--help) usage; exit 0 ;;
            --) shift; break ;;
            -*) die "unknown option: $1" ;;
            *)
                [ -z "$file" ] || die "too many arguments"
                file="$1"
                ;;
        esac
        shift
    done
    while [ "$#" -gt 0 ]; do
        [ -z "$file" ] || die "too many arguments"
        file="$1"
        shift
    done
    diff_settings "${file:-$CONFIG_FILE}"
}

main() {
    local cmd="${1:-}"
    if [ -z "$cmd" ]; then
        usage >&2
        exit 1
    fi
    shift

    case "$cmd" in
        save) save_command "$@" ;;
        load) load_command "$@" ;;
        diff) diff_command "$@" ;;
        help|-h|--help) usage ;;
        *)
            usage >&2
            die "unknown command: $cmd"
            ;;
    esac
}

main "$@"
