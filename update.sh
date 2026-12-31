#!/bin/sh
set -eu

cd "$(dirname "$0")"
# Older dev shells export nix-update modules that shadow the registry version.
unset PYTHONPATH
exec nix run nixpkgs#nix-update -- --flake jailoc "$@"
