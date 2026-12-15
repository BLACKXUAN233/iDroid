#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Builds the injection probe (guest/probe) into build/guest-probe/libidroid-probe.dylib,
# ad hoc signed. It is a one-off check for the Apple Account work: fwprep puts it into
# DYLD_INSERT_LIBRARIES of com.apple.syslogd and com.apple.akd, and its constructor writes
# /private/var/tmp/idroid-inject-probe-<process>.txt. build-apk.sh carries it in
# assets/daemons, which GuestFiles installs in /usr/libexec before fwprep job runs.
set -eu
cd "$(dirname "$0")/.."
O=build/guest-probe
mkdir -p "$O"
T="$O/libidroid-probe.dylib.new"
rm -f "$T"
trap 'rm -f "$T"' EXIT
xcrun -sdk iphoneos clang -arch arm64e -miphoneos-version-min=27.0 -O1 -Wall \
  -dynamiclib -install_name /usr/libexec/libidroid-probe.dylib \
  guest/probe/idroid-probe.c -o "$T"
codesign -f -s - "$T"
mv "$T" "$O/libidroid-probe.dylib"
ls -l "$O/libidroid-probe.dylib"
