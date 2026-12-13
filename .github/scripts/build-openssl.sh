#!/bin/sh
#
# Build an OpenSSL release from source into /opt/openssl-<version>.
#
# usage: build-openssl.sh <version> <sha256>
#
# The release tarball is verified against <sha256> before it is built.
# Only the libraries, headers, the openssl command and the default
# configuration (openssl.cnf) are installed; the tests use the openssl
# command of the same release to generate their certificates.
#
set -eu

VERSION="$1"
SHA256="$2"
PREFIX="/opt/openssl-${VERSION}"

case "$VERSION" in
1.1.1*)
    TAG="OpenSSL_$(echo "$VERSION" | tr . _)"
    ;;
*)
    TAG="openssl-${VERSION}"
    ;;
esac
TARBALL="openssl-${VERSION}.tar.gz"
URL="https://github.com/openssl/openssl/releases/download/${TAG}/${TARBALL}"

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT
cd "$WORKDIR"

curl -fsSL -o "$TARBALL" "$URL"
echo "${SHA256}  ${TARBALL}" | sha256sum -c -
tar -xzf "$TARBALL"
cd "openssl-${VERSION}"

./config --prefix="$PREFIX" --openssldir="$PREFIX/ssl" --libdir=lib no-tests
case "$VERSION" in
1.1.1*)
    make -s -j"$(nproc)"
    ;;
*)
    # build_sw skips the documentation, which the default target of
    # OpenSSL 3.x builds and which takes most of the build time
    make -s -j"$(nproc)" build_sw
    ;;
esac
# install_ssldirs installs openssl.cnf, which the openssl command of
# OpenSSL 1.1.1 needs to create certificate requests
make -s install_sw install_ssldirs
