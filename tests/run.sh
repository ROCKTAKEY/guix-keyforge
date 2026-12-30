#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
for file in scripts/lib/*.sh tests/*.sh; do bash -n "$file"; done
shellcheck -S warning scripts/lib/*.sh tests/*.sh
bash tests/storage.sh
bash tests/keys.sh
