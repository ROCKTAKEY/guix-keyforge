#!/usr/bin/env bash
set -eu
guix time-machine -C channels.scm -- system image -t iso9660 -d system.scm
