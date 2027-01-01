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
client_bundle_is_valid "$TMP/bundle"
CLIENT_LINK="$TMP/client-link"
VPNSCRIPT_LINK="$TMP/vpnc-link"
ln -s "$TMP/bundle/opt/openconnect/sbin/openconnect" "$CLIENT_LINK"
[[ "$(find_base_vpnc_script)" == "$TMP/bundle/opt/openconnect/sbin/vpnc-script" ]]

# Installing the controller wrapper must replace, not follow, a vpnc-script
# symlink that may still point into the downloaded client bundle.
wrapper_dir="$TMP/wrapper-install"
mkdir -p "$wrapper_dir"
LIBEXEC_DIR="$wrapper_dir"
VPNSCRIPT_LINK="$wrapper_dir/openconnectctl-vpnc-script"
CLIENT_LINK="$TMP/bundle/bin/openconnect"
bundle_script="$TMP/bundle/bin/vpnc-script"
printf '#!/bin/sh\necho original-base-script\n' > "$bundle_script"
chmod 0755 "$bundle_script"
ln -s "$bundle_script" "$VPNSCRIPT_LINK"
install_wrapper
[[ ! -L "$VPNSCRIPT_LINK" ]]
grep -qF 'echo original-base-script' "$bundle_script"
[[ "$(find_base_vpnc_script)" == "$bundle_script" ]]
is_control_vpnc_wrapper "$VPNSCRIPT_LINK"

# A previous controller release could copy its wrapper over the bundled base
# script. Reinstalling the same client release must treat that bundle as bad.
cp "$VPNSCRIPT_LINK" "$bundle_script"
if client_bundle_is_valid "$TMP/bundle"; then
    echo 'wrapped bundle script was incorrectly accepted' >&2
    exit 1
fi
if normalize_client_bundle "$TMP/bundle"; then
    echo 'wrapped release script was incorrectly normalized' >&2
    exit 1
fi
printf '#!/bin/sh\necho original-base-script\n' > "$bundle_script"
chmod 0755 "$bundle_script"
client_bundle_is_valid "$TMP/bundle"

# Client upgrades only switch the client link; the stable wrapper stays put.
CLIENT_ROOT="$TMP/clients"
CLIENT_LINK="$wrapper_dir/openconnectctl-client"
mkdir -p "$CLIENT_ROOT/v1/bin" "$CLIENT_ROOT/v2/bin"
printf "#!/bin/sh\\n" > "$CLIENT_ROOT/v1/bin/openconnect"
printf "#!/bin/sh\\n" > "$CLIENT_ROOT/v2/bin/openconnect"
chmod 0755 "$CLIENT_ROOT/v1/bin/openconnect" "$CLIENT_ROOT/v2/bin/openconnect"
switch_client_links v1
[[ -f "$VPNSCRIPT_LINK" && ! -L "$VPNSCRIPT_LINK" ]]
switch_client_links v2
[[ "$(readlink -f "$CLIENT_LINK")" == "$CLIENT_ROOT/v2/bin/openconnect" ]]
[[ -f "$VPNSCRIPT_LINK" && ! -L "$VPNSCRIPT_LINK" ]]

existing_parent="$TMP/existing-parent"
mkdir -p "$existing_parent"
chmod 0755 "$existing_parent"
ensure_password_parent "$existing_parent/password"
[[ "$(stat -c '%a' "$existing_parent")" == 755 ]]

missing_parent="$TMP/missing-parent/password"
ensure_password_parent "$missing_parent"
[[ -d "${missing_parent%/*}" ]]
[[ "$(stat -c '%a' "${missing_parent%/*}")" == 700 ]]
printf 'openconnectctl layout checks passed\n'
