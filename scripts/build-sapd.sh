#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds sapd, the loopback SAP ("Mescal") signer for the Apple Account
# experiment. The signing engine is ipatool v2 (MIT, git cloned here and never
# committed); Unicorn 2.1.4 (GPL-2.0-or-later) is built statically for iOS.
# The Apple assets the engine emulates are downloaded by sapd itself on first
# use and are not part of this repository.
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)

DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode_27.2.app/Contents/Developer}
export DEVELOPER_DIR

# ipatool commit this script was written against; override to move it.
IPATOOL_COMMIT=${IPATOOL_COMMIT:-c06da8805a2093484781bdcf39d9995a6362b530}

O="$ROOT/build/anisette"
D="$O/deps"
S="$D/ipatool"
DIST="$O/dist"
mkdir -p "$O" "$D" "$DIST"

echo "=== go ==="
go version

if [ ! -d "$S/.git" ]; then
  git init -q "$S"
  git -C "$S" remote add origin https://github.com/majd/ipatool.git
fi
git -C "$S" fetch -q --depth 1 origin "$IPATOOL_COMMIT"
git -C "$S" checkout -q --force FETCH_HEAD
mkdir -p "$S/cmd/idroid-sapd"
cp "$ROOT/guest/anisette/sapd/main.go" "$S/cmd/idroid-sapd/main.go"

# A native arm64 build exercises the SAP engine end to end on the runner:
# asset download, setup exchange with Apple and one signature.
echo "=== sapd host build and self-test ==="
(cd "$S" && CGO_ENABLED=1 go build -trimpath -o "$O/sapd-host" ./cmd/idroid-sapd)
"$O/sapd-host" -selftest

echo "=== Unicorn (static, iOS arm64) ==="
# aarch64, not ipatool's build-ios.sh default x86: the SAP engine always creates an
# ARM64 emulator (unicorn.New -> archARM64), so an x86-only library fails with UC_ERR_ARCH.
UD="$O/unicorn"
if [ ! -d "$UD/unicorn-2.1.4" ]; then
  mkdir -p "$UD"
  curl -fsSL --retry 3 https://github.com/unicorn-engine/unicorn/archive/refs/tags/2.1.4.tar.gz -o "$UD/unicorn.tar.gz"
  echo "ea8863f095a0136388694e5a6063afd9bb7650e30243dd6251af59c5ce5601f4  $UD/unicorn.tar.gz" | shasum -a 256 -c -
  tar -xzf "$UD/unicorn.tar.gz" -C "$UD"
  patch -d "$UD/unicorn-2.1.4" -p1 < "$S/tools/patches/unicorn-ios.patch"
fi

SDKROOT=$(xcrun --sdk iphoneos --show-sdk-path)
CC=$(xcrun --sdk iphoneos --find clang)
cmake -S "$UD/unicorn-2.1.4" -B "$UD/build" \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$SDKROOT" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_C_FLAGS='-target arm64-apple-ios15.0' -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF -DUNICORN_ARCH=aarch64 -DUNICORN_BUILD_TESTS=OFF -DUNICORN_INSTALL=OFF
cmake --build "$UD/build" --parallel "$(sysctl -n hw.ncpu)"

echo "=== sapd (iOS arm64, static Unicorn) ==="
(
  cd "$S"
  SDKROOT="$SDKROOT" CC="$CC" IPHONEOS_DEPLOYMENT_TARGET=15.0 \
    GOOS=ios GOARCH=arm64 CGO_ENABLED=1 \
    CGO_LDFLAGS="-Wl,-force_load,$UD/build/libunicorn.a -Wl,-export_dynamic" \
    go build -trimpath -o "$O/sapd" ./cmd/idroid-sapd
)
codesign -f -s - --entitlements "$S/resources/ios-entitlements.plist" "$O/sapd"
file "$O/sapd"
otool -L "$O/sapd"

if ! strings "$O/sapd" | grep -Fq "sapd: listening on"; then
  echo "sapd binary lost its main package markers"; exit 1
fi

cp "$O/sapd" "$DIST/"
(cd "$DIST" && shasum -a 256 sapd > SAPD.SHA256)
ls -l "$DIST"
