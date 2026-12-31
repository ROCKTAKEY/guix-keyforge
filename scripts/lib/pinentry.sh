#!/bin/sh
# pinentry-tty otherwise times out after 60 seconds, including on retries.
exec pinentry-tty --timeout 1800 "$@"
