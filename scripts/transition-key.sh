#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/session.sh"
open_volume vault
list_profiles
echo 'Planned replacement only. Do not use if the old key was compromised.'
read -r -p 'Old profile: ' old
use_profile "$old"
from=$(primary)
confirm "$from"
read -r -p 'New profile: ' new
use_profile "$new"
to=$(primary)
confirm "$to"
open_volume transfer
write_transition "$old" "$new" "$from" "$to" "${work:?}/transfer"
