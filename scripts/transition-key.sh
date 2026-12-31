#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/session.sh"
open_volume vault
profiles=()
list_profiles
(( ${#profiles[@]} )) || { echo "No keys in vault." >&2; exit 1; }
echo 'Planned replacement only. Do not use if the old key was compromised.'
choose_one old 'Old profile' "${profiles[@]}"
use_profile "${old:?}"
from=$(primary)
echo "$old: $from"
choose_one new 'New profile' "${profiles[@]}"
use_profile "${new:?}"
to=$(primary)
echo "$new: $to"
open_volume transfer
write_transition "${old:?}" "${new:?}" "$from" "$to" "${work:?}/transfer"
