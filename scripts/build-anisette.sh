#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds the two nx789j Apple Account pieces for iOS arm64e on an Xcode runner:
#
#   guest/anisette/redwood_anisetted.mm -> build/anisette/dist/redwood_anisetted
#   guest/anisette/inject_store26.m     -> build/anisette/dist/libredwood26_store.dylib
#
# The two libraries they need are fetched here and pinned: apple-auth v0.1.3 (MIT, the
# clean-room ADI implementation) and Mbed TLS v3.6.2 (Apache-2.0). They are not committed.
# apple-auth gets guest/anisette/patches/apple-auth-store-v1-md.patch first: the daemon
# provisions a Store profile bound to its DSID, which v0.1.3 alone does not support.
set -eu
cd "$(dirname "$0")/.."

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode_27.2.app/Contents/Developer ]; then
  DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
  export DEVELOPER_DIR
fi

IOS_MIN=${IOS_MIN:-18.0}
CMAKE_GEN="Unix Makefiles"
if command -v ninja >/dev/null 2>&1; then
  CMAKE_GEN="Ninja"
fi

O=build/anisette
D="$O/deps"
DIST="$O/dist"
mkdir -p "$O" "$D" "$DIST"

if [ ! -d "$D/apple-auth/.git" ]; then
  git clone --depth 1 --branch v0.1.3 https://github.com/apple-auth/apple-auth.git "$D/apple-auth"
fi
if [ ! -d "$D/mbedtls/.git" ]; then
  git clone --depth 1 --branch v3.6.2 https://github.com/Mbed-TLS/mbedtls.git "$D/mbedtls"
fi
# nx789j's Store provisioning patch (store_dsid in ProvisioningSession). Apply it once; a
# second run of this script on the same tree must not double-apply it.
PATCH="$PWD/guest/anisette/patches/apple-auth-store-v1-md.patch"
if ! git -C "$D/apple-auth" apply --reverse --check "$PATCH" 2>/dev/null; then
  git -C "$D/apple-auth" apply "$PATCH"
fi
# 3.6 needs its framework/ submodule for the CMake build.
git -C "$D/mbedtls" submodule update --init --recursive --depth 1

echo "=== Xcode ==="
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version

echo "=== Mbed TLS (static, iOS arm64e) ==="
cmake -S "$D/mbedtls" -B "$D/mbedtls-build" -G "$CMAKE_GEN" \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_ARCHITECTURES=arm64e \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN" \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_BUILD_TYPE=Release \
  -DMBEDTLS_FATAL_WARNINGS=OFF \
  -DENABLE_TESTING=OFF -DENABLE_PROGRAMS=OFF \
  -DUSE_SHARED_MBEDTLS_LIBRARY=OFF -DUSE_STATIC_MBEDTLS_LIBRARY=ON \
  -DCMAKE_INSTALL_PREFIX="$D/mbedtls-install"
cmake --build "$D/mbedtls-build" --target install -j"$(sysctl -n hw.ncpu)"
ls -l "$D/mbedtls-install/lib"

MBED_INC="$D/mbedtls-install/include"
MBED_CRYPTO="$D/mbedtls-install/lib/libmbedcrypto.a"
MBED_X509="$D/mbedtls-install/lib/libmbedx509.a"
for f in "$MBED_INC/mbedtls/version.h" "$MBED_CRYPTO" "$MBED_X509"; do
  [ -f "$f" ] || { echo "missing Mbed TLS file: $f"; exit 1; }
done

echo "=== apple-auth core (static, iOS arm64e) ==="
cmake -S "$D/apple-auth" -B "$D/apple-auth-build" -G "$CMAKE_GEN" \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_ARCHITECTURES=arm64e \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN" \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF \
  -DAPPLE_AUTH_WITH_CLIENT=OFF \
  -DAPPLE_AUTH_WITH_TESTFLIGHT=OFF \
  -DAPPLE_AUTH_BUILD_EXAMPLES=OFF \
  -DMbedTLS_INCLUDE_DIR="$MBED_INC" \
  -DMbedTLS_CRYPTO_LIBRARY="$MBED_CRYPTO" \
  -DMbedTLS_X509_LIBRARY="$MBED_X509"
cmake --build "$D/apple-auth-build" -j"$(sysctl -n hw.ncpu)"
ls -l "$D/apple-auth-build"

# apple-auth only compiles store/core.cpp (generate_kbsync, used for the GrandSlam keybag
# handshake) when TestFlight is enabled, which needs curl and more. Compile just that file
# here and add it to the core archive.
echo "=== apple-auth store core ==="
xcrun --sdk iphoneos clang++ -std=c++20 -arch arm64e -miphoneos-version-min="$IOS_MIN" -Os \
  -fexceptions -frtti -DAPPLE_AUTH_STATIC_DEFINE \
  -Wno-deprecated-declarations -Wno-unused-parameter -Wno-unused-function -Wno-unused-variable \
  -I"$D/apple-auth/include" -I"$D/apple-auth-build/include" -I"$D/apple-auth/src" -I"$MBED_INC" \
  -c "$D/apple-auth/src/store/core.cpp" -o "$O/store_core.o"
libtool -static -o "$O/libapple_auth_adi_arm64e.a" \
  "$D/apple-auth-build/libapple_auth.a" "$O/store_core.o"
ls -l "$O/libapple_auth_adi_arm64e.a"

echo "=== redwood_anisetted ==="
xcrun --sdk iphoneos clang++ -std=c++20 -arch arm64e -miphoneos-version-min="$IOS_MIN" -Os -fobjc-arc \
  -Wno-deprecated-declarations -Wno-unused-parameter -Wno-unused-function -Wno-unused-variable \
  -I"$D/apple-auth/include" -I"$D/apple-auth-build/include" -I"$MBED_INC" \
  guest/anisette/redwood_anisetted.mm "$O/libapple_auth_adi_arm64e.a" \
  "$MBED_CRYPTO" "$MBED_X509" \
  -framework Foundation -framework CoreFoundation -framework Security \
  -o "$O/redwood_anisetted"
codesign -f -s - "$O/redwood_anisetted"
file "$O/redwood_anisetted"

echo "=== libredwood26_store.dylib ==="
xcrun --sdk iphoneos clang -arch arm64e -miphoneos-version-min="$IOS_MIN" -Os -fobjc-arc -fblocks \
  -dynamiclib -install_name /redwood/lib/libredwood26_store.dylib \
  -Wno-deprecated-declarations -Wno-unused-parameter -Wno-unused-function -Wno-unused-variable \
  guest/anisette/inject_store26.m \
  -framework Foundation -framework CoreFoundation -framework Security -lobjc \
  -o "$O/libredwood26_store.dylib"
codesign -f -s - "$O/libredwood26_store.dylib"
file "$O/libredwood26_store.dylib"
otool -L "$O/libredwood26_store.dylib"

if otool -L "$O/libredwood26_store.dylib" | grep -q PrivateFrameworks; then
  echo "shared library links a PrivateFramework"; exit 1
fi
for marker in "127.0.0.1:8099/sign" "NSPPrivateAccessTokenFetcher" "_addiTunesStoreAccountType"; do
  if ! strings "$O/libredwood26_store.dylib" | grep -Fq "$marker"; then
    echo "missing marker in the dylib: $marker"; exit 1
  fi
done

cp "$O/redwood_anisetted" "$O/libredwood26_store.dylib" "$DIST/"

echo "=== redwood_fpdec ==="
xcrun --sdk iphoneos clang -arch arm64e -miphoneos-version-min="$IOS_MIN" -Os \
  -Wno-deprecated-declarations -Wno-unused-parameter -Wno-unused-function -Wno-unused-variable \
  -Iguest/anisette \
  guest/anisette/redwood_fpdec.c \
  -o "$O/redwood_fpdec"
codesign -f -s - "$O/redwood_fpdec"
file "$O/redwood_fpdec"
otool -L "$O/redwood_fpdec"

if otool -L "$O/redwood_fpdec" | grep -q PrivateFrameworks; then
  echo "redwood_fpdec links a PrivateFramework"; exit 1
fi

echo "=== libredwood26_fp.dylib ==="
xcrun --sdk iphoneos clang -arch arm64e -miphoneos-version-min="$IOS_MIN" -Os \
  -dynamiclib -install_name /usr/libexec/libredwood26_fp.dylib \
  -Wno-deprecated-declarations -Wno-unused-parameter -Wno-unused-function -Wno-unused-variable \
  guest/anisette/inject_fp26.c \
  -lobjc \
  -o "$O/libredwood26_fp.dylib"
codesign -f -s - "$O/libredwood26_fp.dylib"
file "$O/libredwood26_fp.dylib"
otool -L "$O/libredwood26_fp.dylib"

if otool -L "$O/libredwood26_fp.dylib" | grep -q PrivateFrameworks; then
  echo "libredwood26_fp.dylib links a PrivateFramework"; exit 1
fi

cp "$O/redwood_fpdec" "$O/libredwood26_fp.dylib" "$DIST/"
cp guest/anisette/com.redwood.anisetted.plist "$DIST/"
(cd "$DIST" && shasum -a 256 redwood_anisetted libredwood26_store.dylib redwood_fpdec libredwood26_fp.dylib > SHA256SUMS)
ls -l "$DIST"
