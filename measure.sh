#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HOPPER_ROOT="${HOPPER_ROOT:-$SCRIPT_DIR/../Hopper-Solana-Zero-copy-State-Framework}"
HOPPER_ROOT="$(cd "$HOPPER_ROOT" && pwd)"

cargo run --manifest-path "$HOPPER_ROOT/Cargo.toml" -p hopper-cli --locked -- \
  profile bench --bench-root "$SCRIPT_DIR" "$@"

