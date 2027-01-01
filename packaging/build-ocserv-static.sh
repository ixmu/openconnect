#!/usr/bin/env sh
# Build a self-contained ocserv + occtl bundle inside Alpine/musl.
set -eu

OCSERV_VERSION=${OCSERV_VERSION:-latest}
GNUTLS_VERSION=${GNUTLS_VERSION:-3.8.9}
OUT_DIR=${OUT_DIR:-/out}
WORK_DIR=${WORK_DIR:-/tmp/ocserv-build}
OCSERV_RELEASE_API=${OCSERV_RELEASE_API:-https://gitlab.com/api/v4/projects/openconnect%2Focserv/releases/permalink/latest}

case "$(uname -m)" in
  x86_64) TARGET=x86_64-musl ;;
  aarch64) TARGET=aarch64-musl ;;
  armv7l|armv7) TARGET=armv7-musl ;;
  *) echo "unsupported build architecture: $(uname -m)" >&2; exit 1 ;;
esac

# Keep the database/authentication integrations that need extra daemons out of
# the portable bundle, but build the requested local features into every binary:
# LZ4, seccomp, liboath, compression, and systemd socket activation. Alpine has
# no gnutls-static package, so build a static GnuTLS into the temporary prefix.
# Alpine also ships elogind headers but no static libsystemd; a small static
# sd-daemon compatibility library is built below so socket activation remains
# available without introducing a shared-library dependency.
apk add --no-cache \
  alpine-sdk autoconf automake libtool meson ninja pkgconf ca-certificates \
  curl jq xz tar file gettext-dev nettle-dev nettle-static libev-dev \
  zlib-dev zlib-static readline-dev readline-static ncurses-dev ncurses-static \
  lz4-dev lz4-static libseccomp-dev libseccomp-static oath-toolkit-dev \
  oath-toolkit-liboath elogind-dev linux-headers

if [ -z "$OCSERV_VERSION" ] || [ "$OCSERV_VERSION" = latest ]; then
  upstream_tag=$(curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 60 "$OCSERV_RELEASE_API" | jq -r '.tag_name // empty')
  [ -n "$upstream_tag" ] || { echo 'cannot resolve the latest ocserv release tag' >&2; exit 1; }
else
  upstream_tag=$OCSERV_VERSION
fi

# ocserv release tags are normally plain numbers, but accepting a leading v
# makes manual workflow dispatches less surprising.
case "$upstream_tag" in
  v*) upstream_tag=${upstream_tag#v} ;;
esac
OCSERV_VERSION=$upstream_tag
printf '%s\n' "$OCSERV_VERSION" | grep -Eq '^[0-9]+([.][0-9]+)+([.-][0-9A-Za-z]+)*$' || {
  echo "unsupported ocserv version: $OCSERV_VERSION" >&2
  exit 1
}

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/src" "$WORK_DIR/pkg" "$OUT_DIR"
cd "$WORK_DIR/src"

GNUTLS_PREFIX="$WORK_DIR/gnutls-prefix"
build_static_gnutls() {
  gnutls_root="$GNUTLS_PREFIX"
  gnutls_url="https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-${GNUTLS_VERSION}.tar.xz"
  curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 180 -o gnutls.tar.xz "$gnutls_url"
  gnutls_dir=$(tar -tJf gnutls.tar.xz | sed -n '1s#/.*##p')
  [ -n "$gnutls_dir" ] || { echo 'cannot determine GnuTLS source directory' >&2; exit 1; }
  tar -xJf gnutls.tar.xz
  cd "$gnutls_dir"
  ./configure \
    --prefix="$gnutls_root" \
    --disable-shared \
    --enable-static \
    --disable-tools \
    --disable-tests \
    --disable-cxx \
    --disable-libdane \
    --disable-nls \
    --without-p11-kit \
    --without-idn \
    --without-tpm \
    --without-zlib \
    --with-included-libtasn1 \
    --with-included-unistring
  make -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)"
  make install
  cd "$WORK_DIR/src"
}

build_static_gnutls

# Alpine v3.21 provides systemd-compatible sd-daemon headers through elogind,
# but not a static libsystemd. ocserv only needs sd_listen_fds() and
# sd_is_socket() for socket activation, so provide those two stable interfaces
# in a tiny static archive. This preserves the systemd socket-activation ABI
# while keeping the published ocserv binaries fully static.
SYSTEMD_PREFIX="$WORK_DIR/systemd-prefix"
build_static_systemd_compat() {
  mkdir -p "$SYSTEMD_PREFIX/include/systemd" "$SYSTEMD_PREFIX/lib"
  cp /usr/include/elogind/systemd/sd-daemon.h "$SYSTEMD_PREFIX/include/systemd/sd-daemon.h"
  cp /usr/include/elogind/systemd/_sd-common.h "$SYSTEMD_PREFIX/include/systemd/_sd-common.h"
  cat > "$WORK_DIR/sd-daemon-compat.c" <<'C'
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#define SD_LISTEN_FDS_START 3

static int parse_env_int(const char *name, int *value) {
  const char *text = getenv(name);
  char *end = NULL;
  long parsed;
  if (text == NULL || *text == '\0')
    return -ENOENT;
  errno = 0;
  parsed = strtol(text, &end, 10);
  if (errno != 0 || end == text || *end != '\0' || parsed < 0 || parsed > INT_MAX)
    return -EINVAL;
  *value = (int) parsed;
  return 0;
}

int sd_listen_fds(int unset_environment) {
  int pid, fds, current_pid, fd;
  if (parse_env_int("LISTEN_PID", &pid) < 0 ||
      parse_env_int("LISTEN_FDS", &fds) < 0)
    return 0;
  current_pid = (int) getpid();
  if (pid != current_pid)
    return 0;
  if (fds > 0) {
    for (fd = SD_LISTEN_FDS_START; fd < SD_LISTEN_FDS_START + fds; fd++) {
      int flags = fcntl(fd, F_GETFD);
      if (flags < 0 || fcntl(fd, F_SETFD, flags | FD_CLOEXEC) < 0)
        return -errno;
    }
  }
  if (unset_environment) {
    unsetenv("LISTEN_PID");
    unsetenv("LISTEN_FDS");
    unsetenv("LISTEN_FDNAMES");
  }
  return fds;
}

int sd_is_socket(int fd, int family, int type, int listening) {
  struct stat st;
  struct sockaddr_storage address;
  socklen_t address_length = sizeof(address);
  int actual_type = 0;
  socklen_t type_length = sizeof(actual_type);
  if (fstat(fd, &st) < 0)
    return -errno;
  if (!S_ISSOCK(st.st_mode))
    return 0;
  if (getsockname(fd, (struct sockaddr *) &address, &address_length) < 0)
    return -errno;
  if (family > 0 && address.ss_family != (sa_family_t) family)
    return 0;
  if (type > 0) {
    if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &actual_type, &type_length) < 0)
      return -errno;
    if (actual_type != type)
      return 0;
  }
  if (listening >= 0) {
    int accepting = 0;
    socklen_t accepting_length = sizeof(accepting);
    if (getsockopt(fd, SOL_SOCKET, SO_ACCEPTCONN, &accepting, &accepting_length) < 0)
      return -errno;
    if (!!accepting != !!listening)
      return 0;
  }
  return 1;
}
C
  cc -std=c99 -Os -ffunction-sections -fdata-sections -I"$SYSTEMD_PREFIX/include" \
    -c "$WORK_DIR/sd-daemon-compat.c" -o "$WORK_DIR/sd-daemon-compat.o"
  ar rcs "$SYSTEMD_PREFIX/lib/libsystemd.a" "$WORK_DIR/sd-daemon-compat.o"
}
build_static_systemd_compat
export PKG_CONFIG_PATH="$GNUTLS_PREFIX/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export CPPFLAGS="-I$SYSTEMD_PREFIX/include -I$GNUTLS_PREFIX/include${CPPFLAGS:+ $CPPFLAGS}"
export LDFLAGS="-L$SYSTEMD_PREFIX/lib -L$GNUTLS_PREFIX/lib${LDFLAGS:+ $LDFLAGS}"

# The official release tarball contains generated files and bundled sources.
# Fall back to the GitLab archive for tags that are not mirrored on infradead.
src_url="https://www.infradead.org/ocserv/download/ocserv-${OCSERV_VERSION}.tar.xz"
if ! curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 180 -o ocserv.tar.xz "$src_url"; then
  src_url="https://gitlab.com/openconnect/ocserv/-/archive/${OCSERV_VERSION}/ocserv-${OCSERV_VERSION}.tar.gz"
  curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 180 -o ocserv.tar.gz "$src_url"
fi

case "$src_url" in
  *.tar.xz)
    src_dir=$(tar -tJf ocserv.tar.xz | sed -n '1s#/.*##p')
    [ -n "$src_dir" ] || { echo 'cannot determine ocserv source directory' >&2; exit 1; }
    tar -xJf ocserv.tar.xz
    ;;
  *)
    src_dir=$(tar -tzf ocserv.tar.gz | sed -n '1s#/.*##p')
    [ -n "$src_dir" ] || { echo 'cannot determine ocserv source directory' >&2; exit 1; }
    tar -xzf ocserv.tar.gz
    ;;
esac
cd "$src_dir"

# The static libseccomp archive contains a generated helper also named
# `in_word_set`, which collides with ocserv's gperf HTTP-header table when the
# linker pulls both objects into a fully static binary. Give ocserv's private
# table a project-specific symbol name before Meson regenerates it.
if [ -f src/http-heads.gperf ]; then
  sed -i '/^%readonly-tables$/a %define function-name oc_http_in_word_set' src/http-heads.gperf
fi
for generated_source in src/http-heads.gperf src/http-heads.h src/http-heads.c src/worker-http.c; do
  if [ -f "$generated_source" ]; then
    sed -i 's/in_word_set/oc_http_in_word_set/g' "$generated_source"
  fi
done

# ocserv's upstream Meson file normally asks for shared dependencies. Mark the
# required libraries static so Meson does not record an absolute .so path in
# the final link command.
sed -i \
  -e "s/dependency('gnutls',  version:/dependency('gnutls',  static: true, version:/" \
  -e "s/dependency('nettle',  version:/dependency('nettle',  static: true, version:/" \
  -e "s/cc.find_library('ev', required: true)/cc.find_library('ev', required: true, static: true)/" \
  -e "s/dependency('liboath', required:/dependency('liboath', static: true, required:/" \
  -e "s/cc.find_library('seccomp',/cc.find_library('seccomp', static: true,/" \
  -e "s|cc.find_library('systemd',|cc.find_library('systemd', static: true, dirs: ['${SYSTEMD_PREFIX}/lib'],|" \
  -e "s/dependency('liblz4', required:/dependency('liblz4', static: true, required:/" \
  meson.build

# Use bundled talloc/protobuf/llhttp sources when available and avoid optional
# integrations that would pull in dynamic libraries or host-specific services.
meson setup build \
  --prefix=/opt/ocserv \
  --bindir=bin \
  --sbindir=sbin \
  --libexecdir=libexec \
  --sysconfdir=/etc \
  --localstatedir=/var \
  -Dtests=false \
  -Droot-tests=false \
  -Dtun-tests=false \
  -Dpam=disabled \
  -Dradius=disabled \
  -Dgssapi=disabled \
  -Dliboath=enabled \
  -Dlibnl=disabled \
  -Dmaxmind=disabled \
  -Dlz4=enabled \
  -Dseccomp=enabled \
  -Dsystemd=enabled \
  -Doidc-auth=disabled \
  -Dutmp=disabled \
  -Dlibwrap=disabled \
  -Dsock-diag=disabled \
  -Dcompression=enabled \
  -Dlocal-talloc=true \
  -Dlocal-protobuf=true \
  -Dlocal-llhttp=true \
  -Dfirewall-script=nftables \
  -Dassume-glibc=false \
  -Dc_args='-Os -ffunction-sections -fdata-sections' \
  -Dc_link_args="-static -static-libgcc -Wl,--gc-sections -L${SYSTEMD_PREFIX}/lib -L${GNUTLS_PREFIX}/lib -lncurses" \
  -Dcpp_link_args="-static -static-libgcc -Wl,--gc-sections -L${SYSTEMD_PREFIX}/lib -L${GNUTLS_PREFIX}/lib -lncurses"
meson compile -C build -j "$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)"
DESTDIR="$WORK_DIR/pkg" meson install -C build --strip
if [ -f "$WORK_DIR/pkg/opt/ocserv/libexec/ocserv-fw-nftables" ] && [ ! -e "$WORK_DIR/pkg/opt/ocserv/libexec/ocserv-fw" ]; then
  mv "$WORK_DIR/pkg/opt/ocserv/libexec/ocserv-fw-nftables" "$WORK_DIR/pkg/opt/ocserv/libexec/ocserv-fw"
fi

# Keep a usable example close to the package. It intentionally references
# placeholder certificates and must be edited before starting a real server.
if [ -f doc/sample.config ]; then
  install -D -m 0644 doc/sample.config "$WORK_DIR/pkg/etc/ocserv/ocserv.conf.example"
fi
if [ -f COPYING ]; then
  install -D -m 0644 COPYING "$WORK_DIR/pkg/share/licenses/ocserv/COPYING"
fi
if [ -f README.md ]; then
  install -D -m 0644 README.md "$WORK_DIR/pkg/share/doc/ocserv/README.md"
fi

for binary in \
  "$WORK_DIR/pkg/opt/ocserv/sbin/ocserv" \
  "$WORK_DIR/pkg/opt/ocserv/sbin/ocserv-worker" \
  "$WORK_DIR/pkg/opt/ocserv/bin/occtl" \
  "$WORK_DIR/pkg/opt/ocserv/bin/ocpasswd"; do
  [ -x "$binary" ] || { echo "missing installed binary: $binary" >&2; exit 1; }
done
[ -x "$WORK_DIR/pkg/opt/ocserv/libexec/ocserv-fw" ] || {
  echo 'missing installed ocserv-fw script' >&2
  exit 1
}

cat > "$WORK_DIR/pkg/build-info.json" <<JSON
{
  "ocserv_version": "${OCSERV_VERSION}",
  "ocserv_tag": "${upstream_tag}",
  "target": "${TARGET}",
  "libc": "musl",
  "source_url": "${src_url}",
  "gnutls_version": "${GNUTLS_VERSION}",
  "features": {
    "authentication": ["plain"],
    "firewall_script": "nftables",
    "compression": true,
    "lz4": true,
    "seccomp": true,
    "liboath": true,
    "systemd_socket_activation": true,
    "systemd_implementation": "static sd-daemon compatibility library",
    "optional_integrations": false
  }
}
JSON
cat > "$WORK_DIR/pkg/share/licenses/ocserv/NOTICE" <<NOTICE
This bundle contains ocserv ${OCSERV_VERSION}.
See share/licenses/ocserv/COPYING and the upstream source distribution for full terms.
NOTICE

# Check every ELF executable. Scripts such as ocserv-fw are intentionally
# skipped; all compiled programs must be statically linked before publishing.
find "$WORK_DIR/pkg" -type f -perm -u+x -print | while IFS= read -r executable; do
  description=$(file "$executable")
  case "$description" in
    *ELF*)
      printf '%s\n' "$description" | grep -qi 'static' || {
        echo "build is not statically linked: $executable" >&2
        echo "$description" >&2
        exit 1
      }
      ;;
  esac
done

archive="$OUT_DIR/ocserv-${OCSERV_VERSION}-linux-${TARGET}.tar.xz"
tar -C "$WORK_DIR/pkg" -cJf "$archive" opt etc share build-info.json
( cd "$OUT_DIR" && sha256sum "$(basename "$archive")" > "$(basename "$archive").sha256" )
printf '%s\n' "$archive"
