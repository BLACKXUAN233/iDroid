# Apple Account anisette experiment

These files come from
[GIT-LINCC/nx789j-hakios-ios26](https://github.com/GIT-LINCC/nx789j-hakios-ios26)
(`userland/redwood_anisetted.mm`, `redwood_anisette_util.h`, `inject_store26.m` and
`com.redwood.anisetted.plist`), which is licensed under the Mozilla Public License 2.0.

They are the pieces that answer Apple's ADI/anisette requirement without the SEP:

- `redwood_anisetted.mm` is a loopback HTTP daemon (127.0.0.1:6969) that provisions a
  software ADI through the clean-room [apple-auth](https://github.com/apple-auth/apple-auth)
  library (MIT) and Mbed TLS (Apache-2.0), entirely on the device.
- `inject_store26.m` is an injection library that redirects AuthKit/accountsd/cloudd/apsd
  requests to that loopback daemon and relaxes the SEP-backed key paths.

`scripts/build-anisette.sh` builds both for iOS arm64e in CI. The libraries are fetched there
and not committed. `com.redwood.anisetted.plist` is kept for reference; the daemon is started
from a job added to the existing `launchd.plist` in the device's firmware root.

`sapd/` is the loopback SAP ("Mescal") signer that `inject_store26.m` asks at
`127.0.0.1:8099/sign`; without it App Store fails with `AMSErrorDomain` 12/100/204. Its signing
engine is ipatool v2 (MIT), cloned by `scripts/build-sapd.sh`; Unicorn 2.1.4
(GPL-2.0-or-later) is linked statically for iOS. The Apple media assets ipatool emulates are
downloaded by sapd on first use into `Library/Caches/ipatool/sap` under its `-home` and are
never committed. `macos_nac_relay.m` (MPL-2.0, from nx789j) is the temporary AAAbsintheSigner
relay for the macOS 27 CI runner; it exists only to sign the account's first iCloud Terms
acceptance and is not needed on the device.

This is an experiment on a fork, not part of upstream iDroid.

## Device notes (iDroid, iOS 27.2.1 / 24B156)

- Root files under the app data directory: `redwood_anisetted` and `sapd` in
  `/usr/libexec/`, `libredwood26_store.dylib` in `/usr/libexec/`, and jobs for
  `com.redwood.anisetted` / `com.redwood.sapd` added to
  `/System/Library/xpc/launchd.plist`.
- `/private/var/hakios_sapd/anisette_url.txt` = `http://127.0.0.1:6969` (the loopback
  anisette daemon).
- `/private/var/hakios_sapd/nac_signer.conf` points at the AAAbsintheSigner relay
  (`127.0.0.1:19836`, reached with `adb reverse`); needed only for the first iCloud
  Terms acceptance.
- `/private/var/hakios_sapd/auth_native_mode.txt` = `itunes-ua`. The default `fast`
  rewrite of `auth.itunes.apple.com/auth/v1/native` to `/fast` returns a response AMS
  cannot decode on iOS 27.2.1 (`AMSErrorDomain` 301); `off` yields
  `AMSVerifyCredentialsTask` "authentication failed" (`AMSErrorDomain` 0). Keeping the
  native path with the iTunes user agent lets App Store sign-in and the iTunes Store
  account be created.
- `inject_store26.m` is injected with `files/ikernel.args`:
  `--only` (process list), `--guest-env DYLD_INSERT_LIBRARIES=/usr/libexec/libredwood26_store.dylib`.
  The list buffer is 256 bytes in the guest kernel, so keep it short.
- On iOS 27.2.1 a valid App Store login needs all of: anisette, `sapd` (Mescal), the
  secured keychain (`SecItemAdd`/`SecItemUpdate` interpose when Substrate is absent),
  and the `itunes-ua` auth-native mode.
