#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
bash -n "$ROOT/openconnectctl"
sh -n "$ROOT/packaging/build-static.sh"
sh -n "$ROOT/packaging/build-ocserv-static.sh"
"$ROOT/tests/openconnectctl-layout.sh"
grep -q '^ExecStart=/usr/local/sbin/openconnectctl connect$' "$ROOT/packaging/openconnectctl.service"
grep -q '^MODE="gateway"$' "$ROOT/openconnectctl"
grep -q 'MODE=${MODE:-gateway}' "$ROOT/openconnectctl"
grep -q 'local mode=gateway ' "$ROOT/openconnectctl"
printf 'syntax checks passed\n'
