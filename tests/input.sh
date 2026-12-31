#!/usr/bin/env bash
set -euo pipefail
source scripts/lib/input.sh
choose_one result Profile 23 demo <<< 1
[[ ${result:?} == 23 ]]
choose_one result Profile only <<< ''
[[ $result == only ]]
choose_one result Export --default-first skip daily <<< ''
[[ $result == skip ]]
if choose_one result Profile work personal <<< ''; then exit 1; fi
if choose_one result Profile work personal <<< 3; then exit 1; fi
fp=PRIMARY
inventory() {
    printf '%s\n' 'PRIMARY c + 0 -' 'OLD s + 0 revoked' 'SIGN s + 0 -' 'ENC e + 0 -'
}
targets=()
choose_targets renew <<< '2 3'
[[ ${targets[*]} == 'SIGN ENC' ]]
choose_targets renew <<< 1
[[ ${targets[*]} == PRIMARY ]]
choose_targets revoke <<< 1
[[ ${targets[*]} == SIGN ]]
for bad in '1 2' '2 2' 0 '1+1' 99 ''; do
    if choose_targets renew <<< "$bad"; then exit 1; fi
done
if choose_targets revoke <<< '1 2'; then exit 1; fi
