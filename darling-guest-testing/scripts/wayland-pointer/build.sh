#!/bin/bash
# Builds the persistent virtual pointer of headless sway tests: scripts/wayland-pointer/build.sh <out>
# Needs wayland-scanner and libwayland-client (Debian: libwayland-bin, libwayland-dev).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=${1:?usage: build.sh <output binary>}
gen=$(mktemp -d); trap 'rm -rf "$gen"' EXIT
wayland-scanner client-header "$here/virtual-pointer.xml" "$gen/virtual-pointer-client.h"
wayland-scanner private-code "$here/virtual-pointer.xml" "$gen/virtual-pointer.c"
cc -O2 -Wall -I"$gen" -o "$out" "$here/wayland-pointer.c" "$gen/virtual-pointer.c" $(pkg-config --cflags --libs wayland-client)
