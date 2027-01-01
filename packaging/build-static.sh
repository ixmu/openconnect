#!/usr/bin/env sh
# Build a self-contained OpenConnect + vpnc-script bundle inside Alpine/musl.
set -eu

# Pass OPENCONNECT_VERSION=latest (or leave it unset) to resolve the latest
# upstream OpenConnect release. A concrete version is useful for reproducible
# builds and is what the release workflow passes after resolving the tag.
OPENCONNECT_VERSION=${OPENCONNECT_VERSION:-latest}
VPNSCRIPT_REF=${VPNSCRIPT_REF:-master}
OUT_DIR=${OUT_DIR:-/out}
WORK_DIR=${WORK_DIR:-/tmp/openconnect-build}
OPENCONNECT_RELEASE_API=${OPENCONNECT_RELEASE_API:-https://gitlab.com/api/v4/projects/openconnect%2Fopenconnect/releases/permalink/latest}

case "$(uname -m)" in
  x86_64) TARGET=x86_64-musl ;;
  aarch64) TARGET=aarch64-musl ;;
  armv7l|armv7) TARGET=armv7-musl ;;
  *) echo "unsupported build architecture: $(uname -m)" >&2; exit 1 ;;
esac

apk add --no-cache \
  alpine-sdk autoconf automake libtool pkgconf gettext-dev openssl-dev openssl-libs-static zlib-dev zlib-static xz-dev xz-static \
  libxml2-dev libxml2-static linux-headers ca-certificates curl jq xz tar file

if [ -z "$OPENCONNECT_VERSION" ] || [ "$OPENCONNECT_VERSION" = latest ]; then
  upstream_tag=$(curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 60 "$OPENCONNECT_RELEASE_API" | jq -r '.tag_name // empty')
  [ -n "$upstream_tag" ] || { echo 'cannot resolve the latest OpenConnect release tag' >&2; exit 1; }
else
  upstream_tag=$OPENCONNECT_VERSION
  case "$upstream_tag" in
    v*) ;;
    *) upstream_tag="v$upstream_tag" ;;
  esac
fi

OPENCONNECT_VERSION=${upstream_tag#v}
printf '%s\n' "$OPENCONNECT_VERSION" | grep -Eq '^[0-9]+([.][0-9]+)+([.-][0-9A-Za-z]+)*$' || {
  echo "unsupported OpenConnect version: $OPENCONNECT_VERSION" >&2
  exit 1
}

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/src" "$WORK_DIR/pkg/bin" "$WORK_DIR/pkg/share/licenses/openconnect" "$OUT_DIR"
cd "$WORK_DIR/src"

src_url="https://gitlab.com/openconnect/openconnect/-/archive/${upstream_tag}/openconnect-${upstream_tag}.tar.gz"
curl --fail --silent --show-error --location --retry 3 --connect-timeout 15 --max-time 180 -o openconnect.tar.gz "$src_url"
src_dir=$(tar -tzf openconnect.tar.gz | sed -n '1s#/.*##p')
[ -n "$src_dir" ] || { echo 'cannot determine source directory' >&2; exit 1; }
tar -xzf openconnect.tar.gz
cd "$src_dir"

autoreconf -fi

# Keep the release broadly portable: optional system integrations are disabled so
# the resulting binary can run on a minimal musl host. TLS, XML and zlib remain.
./configure \
  --prefix=/opt/openconnect \
  --disable-shared --enable-static \
  --with-openssl \
  --without-gnutls \
  --with-vpnc-script=/opt/openconnect/bin/vpnc-script \
  --without-libproxy \
  --without-libpskc \
  --without-stoken \
  --without-libpcsclite \
  --disable-nls \
  CFLAGS="-Os -ffunction-sections -fdata-sections" \
  LDFLAGS="-static -static-libgcc -Wl,-static -Wl,--gc-sections" \
  LIBS="-lz -llzma"
make LDFLAGS="-all-static -static -static-libgcc -Wl,--gc-sections" -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)"
make DESTDIR="$WORK_DIR/pkg" install-strip

# OpenConnect installs in sbin on some releases and bin on others.
if [ ! -x "$WORK_DIR/pkg/bin/openconnect" ] && [ -x "$WORK_DIR/pkg/opt/openconnect/sbin/openconnect" ]; then
  mv "$WORK_DIR/pkg/opt/openconnect/sbin/openconnect" "$WORK_DIR/pkg/bin/openconnect"
fi
if [ ! -x "$WORK_DIR/pkg/bin/openconnect" ] && [ -x "$WORK_DIR/pkg/opt/openconnect/bin/openconnect" ]; then
  mv "$WORK_DIR/pkg/opt/openconnect/bin/openconnect" "$WORK_DIR/pkg/bin/openconnect"
fi
[ -x "$WORK_DIR/pkg/bin/openconnect" ] || { echo 'openconnect binary was not installed' >&2; exit 1; }

curl --fail --silent --show-error --location --retry 3 --connect-timeout 15 --max-time 120 \
  -o "$WORK_DIR/pkg/bin/vpnc-script" \
  "https://gitlab.com/openconnect/vpnc-scripts/-/raw/${VPNSCRIPT_REF}/vpnc-script"
chmod 0755 "$WORK_DIR/pkg/bin/openconnect" "$WORK_DIR/pkg/bin/vpnc-script"

cat > "$WORK_DIR/pkg/build-info.json" <<JSON
{
  "openconnect_version": "${OPENCONNECT_VERSION}",
  "openconnect_tag": "${upstream_tag}",
  "target": "${TARGET}",
  "libc": "musl",
  "vpnc_script_ref": "${VPNSCRIPT_REF}",
  "source_url": "${src_url}"
}
JSON
cat > "$WORK_DIR/pkg/share/licenses/openconnect/NOTICE" <<NOTICE
This bundle contains OpenConnect ${OPENCONNECT_VERSION} and vpnc-script.
See the upstream source distributions and repository licenses for full terms.
NOTICE

# A static-link check catches accidental dynamic builds before publishing.
file "$WORK_DIR/pkg/bin/openconnect" | grep -qi 'static' || {
  echo 'build is not statically linked:' >&2
  file "$WORK_DIR/pkg/bin/openconnect" >&2
  exit 1
}

archive="$OUT_DIR/openconnect-${OPENCONNECT_VERSION}-linux-${TARGET}.tar.xz"
tar -C "$WORK_DIR/pkg" -cJf "$archive" bin build-info.json share
( cd "$OUT_DIR" && sha256sum "$(basename "$archive")" > SHA256SUMS )
printf '%s\n' "$archive"
