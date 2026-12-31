#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
for file in scripts/*.sh scripts/lib/*.sh tests/*.sh; do bash -n "$file"; done
shellcheck -S warning scripts/*.sh scripts/lib/*.sh tests/*.sh
bash tests/storage.sh
bash tests/management.sh
bash tests/input.sh
python3 tests/menu.py
python3 tests/format.py
python3 tests/luks.py
python3 tests/subpass.py
bash tests/cache.sh
bash tests/keys.sh
bash tests/passphrase.sh
bash tests/profiles.sh
bash tests/suites.sh
