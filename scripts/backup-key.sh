#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
case "$*" in
    '') vault; backup ;;
    --all)
        open_volume vault
        open_volume backup
        save_all "${work:?}/backup" ;;
    *) echo 'Usage: bash backup-key.sh [--all]' >&2; exit 1 ;;
esac
