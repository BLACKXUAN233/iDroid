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

This is an experiment on a fork, not part of upstream iDroid.
