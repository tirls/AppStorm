# ipatool Store engine

Since November 2026 Apple rejects App Store commerce requests (`volumeStoreDownloadProduct`,
`redownload`, `updateProduct`, purchase and sign-in) that do not carry a Store AMD device proof,
and the preferred download endpoint `ent/download` needs a `kbsync` blob. Without them the
requests fail with HTTP 403 and an empty body.

ipatool 2.8 produces both locally by running pinned macOS 27 components (AppleMediaServices,
`adid`, `fairplayd`, FairPlayIOKit, CommerceKit) in Unicorn. Asspp links ipatool as a Go
library instead of porting that code.

## Layout

| Path | Purpose |
|---|---|
| `IPAToolBridge/overlay/pkg/appstore/appstore_asspp.go` | Copied into ipatool. `ResolveDownload` runs ipatool's download request chain and returns the package URL, sinfs and metadata without transferring the IPA. |
| `IPAToolBridge/overlay/asspp/bridge/` | Copied into ipatool. cgo exports `AssppIPAToolCall`, `AssppIPAToolCancel`, `AssppIPAToolFree` (JSON in, JSON out). One ipatool session per account: its Store session, device provisioning and kbsync cache live in the iOS keychain (`keychain.go`, this device only, never synced), its cookie jar under Application Support. ipatool's saved password is dropped before it reaches the keychain or the app. |
| `Resources/Scripts/build.ipatool.sh` | Fetches the pinned ipatool and Unicorn revisions, builds Unicorn's TCI interpreter (AArch64 guest, no JIT) and the Go c-archive for `iphoneos`, and writes `Configuration/IPATool.generated.xcconfig`. |
| `IPAToolBridge/overlay/pkg/appstore/appstore_asspp_storefronts.go` | Seeds ipatool v2.8.0's storefront table. Later ipatool requests `availableStoreFronts` through the emulated Store client, which returns non-200 on iOS and breaks redownload. |
| `IPAToolBridge/overlay/internal/sap/assets/asspp_overlay.go` | Memoized `assets.Load`, first-use progress and the status Settings shows; transferred bytes are counted per HTTP range request (`readRange`). `build.ipatool.sh` renames the wrapped ipatool functions and inserts two diagnostics in the download chain; it fails if those sources changed. |
| `IPAToolBridge/overlay/internal/sap/unicorn/asspp_overlay.go` | Keeps a large Unicorn translation buffer on iOS. ipatool e4b0aae bounds it to 4 MB everywhere; with Asspp's TCI interpreter that crashed the first sign-in (SIGSEGV in `Engine.StartBounded` during ADI provisioning). iOS caps the address space and Unicorn exits the app when it cannot map the buffer ("Could not allocate dynamic translator buffer"), and one Store AMD proof runs up to five engines at once, so iOS caps each buffer at 256 MB (smaller, down to 64 MB, if 256 MB cannot be mapped) and logs the size chosen. `IPATool.swift` logs each operation's duration, memory footprint, peak and virtual size. |
| `AppStorm/Backend/AppStore/IPATool.swift` | Swift wrapper. Compiled against the bridge only when `ASSPP_IPATOOL` is defined by the generated xcconfig. |

Builds without the bridge (simulator, macOS, or a checkout where the script did not run) keep
the ApplePackage store path, which Apple now rejects for downloads.

## Building

```bash
Resources/Scripts/build.ipatool.sh
```

Requires Xcode, CMake and Go (`GOTOOLCHAIN=auto` downloads the version ipatool's `go.mod`
asks for). `compile.release.mobile.ci.sh` runs it automatically; set `APPSTORM_IPATOOL=0` to skip.

## Runtime behaviour

- Sign-in uses ipatool's native flow, including Store device provisioning. Accounts saved by
  older versions have no ipatool session and must sign in again before downloading.
- The password is used for one sign-in only. When the password token expires, the user signs
  in again from the account's details; App Storm does not replay a saved password.
- State that earlier versions kept in `keychain.json` is moved into the keychain the first time
  the account's session opens, and the file is deleted.
- The first Store operation downloads and verifies the Apple components (several hundred MB transferred) from
  Apple's CDN (ranges of the macOS 27.0.1 restore image) into `Library/Caches/ipatool`.
  Nothing from Apple is bundled with the app.
- All guest code runs in Unicorn's TCI interpreter because iOS forbids JIT for sideloaded
  apps. Expect operations to be much slower than ipatool on a desktop.

## Updating ipatool

Bump `IPATOOL_REVISION` in `build.ipatool.sh`. `appstore_asspp.go` calls ipatool internals
(`sendDownloadProduct`, `downloadPackagePlatform`, `lookupLatestExternalVersionID`), so check
that they still exist with the same signatures.

## Licences

ipatool is MIT licensed. Unicorn is GPLv2; distributing an app that statically links it must
follow GPLv2, including offering the corresponding source.
