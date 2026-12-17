#!/bin/sh
set -eu

CDPATH='' cd "$(dirname "$0")"
exec sh ../scripts/bump_release.sh . "$@"
