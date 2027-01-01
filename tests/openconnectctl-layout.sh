#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# Source function definitions without executing the command dispatcher.
sed '$d' "$ROOT/openconnectctl" > "$TMP/openconnectctl-functions.sh"
# shellcheck disable=SC1090
source "$TMP/openconnectctl-functions.sh"

repo=$(normalize_github_repo 'https://github.com/ixmu/openconnect.git')
[[ "$repo" == ixmu/openconnect ]]

mkdir -p "$TMP/bundle/opt/openconnect/sbin"
printf '#!/bin/sh\n' > "$TMP/bundle/opt/openconnect/sbin/openconnect"
printf '#!/bin/sh\n' > "$TMP/bundle/opt/openconnect/sbin/vpnc-script"
chmod 0755 "$TMP/bundle/opt/openconnect/sbin/openconnect" "$TMP/bundle/opt/openconnect/sbin/vpnc-script"
normalize_client_bundle "$TMP/bundle"
[[ -x "$TMP/bundle/bin/openconnect" ]]
[[ -x "$TMP/bundle/bin/vpnc-script" ]]
[[ "$(client_bundle_file "$TMP/bundle" openconnect)" == "$TMP/bundle/bin/openconnect" ]]
printf 'openconnectctl layout checks passed\n'
