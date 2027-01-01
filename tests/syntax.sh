#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
bash -n "$ROOT/openconnectctl"
sh -n "$ROOT/packaging/build-static.sh"
sh -n "$ROOT/packaging/build-ocserv-static.sh"
"$ROOT/tests/openconnectctl-layout.sh"
grep -q '^ExecStart=/usr/local/sbin/openconnectctl connect$' "$ROOT/packaging/openconnectctl.service"
grep -q '^INSTALL_PATH="/usr/local/sbin/openconnectctl"$' "$ROOT/openconnectctl"
grep -q '^LIBEXEC_DIR="/usr/local/libexec"$' "$ROOT/openconnectctl"
grep -q '^SERVICE_PATH="/etc/systemd/system/openconnectctl.service"$' "$ROOT/openconnectctl"
grep -q '^CONFIG_FILE="/etc/openconnectctl.conf"$' "$ROOT/openconnectctl"
grep -q '^STATE_DIR="/var/lib/openconnectctl"$' "$ROOT/openconnectctl"
grep -q '^CLIENT_ROOT="/opt/openconnectctl/clients"$' "$ROOT/openconnectctl"
grep -q '^MODE="gateway"$' "$ROOT/openconnectctl"
grep -q 'MODE=${MODE:-gateway}' "$ROOT/openconnectctl"
grep -q 'local mode=gateway ' "$ROOT/openconnectctl"
script_version=$(sed -n 's/^VERSION="\([^"]*\)"/\1/p' "$ROOT/openconnectctl")
[[ "$(<"$ROOT/VERSION")" == "$script_version" ]]
printf 'syntax checks passed\n'
