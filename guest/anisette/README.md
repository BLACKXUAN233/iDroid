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
