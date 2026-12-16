#!/bin/sh

set -eu

cd "$(dirname "$0")"
sh ../scripts/check_build.sh .
. ./build_defines.sh

flutter build appbundle
sh ../scripts/check_build.sh .

open build/app/outputs/bundle/release
