#!/bin/sh
# Keep each vault credential for at most 30 minutes, even if used repeatedly.
exec gpg-agent --default-cache-ttl 1800 --max-cache-ttl 1800 --no-allow-external-cache "$@"
