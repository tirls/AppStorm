# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

**Note**: `CLAUDE.md` is a symlink to `AGENTS.md`. Edit `AGENTS.md` directly.

## Project Overview

App Storm is an independent multi-account iOS app & IPA client (combining Asspp and ipatool) for searching, downloading, and installing IPA files. iOS is the released platform; the macOS app still builds but is not released. It uses an Xcode workspace (`AppStorm.xcworkspace`). On iOS, sign-in, licenses, download resolution and version history go through ipatool (`IPAToolBridge/`); [ApplePackage](https://github.com/Lakr233/ApplePackage) provides search/lookup, IPA handling and signature injection, and the macOS Store client.

Bundle ID: `io.github.tirls.AppStorm`. Deployment targets: iOS 17.0, macOS 15.0. Supports iPhone, iPad, and Mac (native, not Catalyst). There are no Xcode test targets. Run `bash Resources/Scripts/check.downloads.sh` for Swift regression and localization checks. See `Resources/Document/DOWNLOAD_VERIFICATION.md` for the Digger loopback, real ApplePackage models and device checks.

## Build Commands

```bash
# Build for iOS (device)
xcodebuild -workspace AppStorm.xcworkspace -scheme AppStorm -configuration Debug -destination 'generic/platform=iOS' build | xcbeautify

# Build for macOS
xcodebuild -workspace AppStorm.xcworkspace -scheme AppStorm -configuration Debug -destination 'platform=macOS' build | xcbeautify

# Build for iOS simulator
xcodebuild -workspace AppStorm.xcworkspace -scheme AppStorm -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 16' build | xcbeautify

# CI release build (iOS IPA, unsigned). Starts with `git clean -fdx` + `git reset --hard`, deleting
# uncommitted work and ignored files (Developer.xcconfig), so it refuses to run outside CI. To run it
# locally, the user commits or stashes first and sets APPSTORM_ALLOW_CLEAN=1; agents never set it.
./Resources/Scripts/compile.release.mobile.ci.sh "$(pwd)" "$(pwd)/AppStorm.ipa"

# macOS zip (builds, but is not released). Same CI-only guard as above.
./Resources/Scripts/compile.release.osx.sh "$(pwd)" "$(pwd)/AppStorm.zip"
```

**Important**: Always use `AppStorm.xcworkspace` (not `.xcodeproj`) because the workspace manages SPM package resolution. Always pipe xcodebuild output through `xcbeautify` to reduce output verbosity and save tokens.

## Code Signing Setup

`Configuration/Developer.xcconfig` is gitignored and must exist for builds. It provides code signing settings:

```
DEVELOPMENT_TEAM = <your team ID>
CODE_SIGN_STYLE = Automatic
CODE_SIGN_IDENTITY = Apple Development
```

A build phase script errors if this file is missing. The CI scripts generate a no-signing version automatically.

## Build Configuration

xcconfig hierarchy: `Debug.xcconfig`/`Release.xcconfig` → `Base.xcconfig` → `Version.xcconfig`, plus `Developer.xcconfig` for signing. Version numbers are in `Configuration/Version.xcconfig` (single source of truth; the app target sets no `MARKETING_VERSION` of its own). CI builds pass `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` from `Resources/Scripts/version.sh`, which adds one to the patch per first-parent commit on main since that line last changed and uses the first-parent commit count as the build number.

## CI and Releases

- `.github/workflows/build.yml` builds the iOS IPA (with the ipatool bridge) on pull requests to `main` and when run by hand (`workflow_dispatch`); pushes trigger nothing. the macOS app is not built or released (no ipatool engine there yet). It caches Unicorn, Go and Swift packages outside the checkout (`APPSTORM_IPATOOL_WORK`, `APPSTORM_SPM_DIR`). Run by hand on `main`, it also publishes release `v<version>` (marked Latest only if that commit is still main's tip) with `AppStorm.ipa` and `sidestore.json` (a SideStore/AltStore source written by `Resources/Scripts/sidestore.source.py` from the IPA's own Info.plist).
- Swift packages hosted under `github.com/Lakr233` resolve through forks under `github.com/tirls` via `AppStorm.xcworkspace/xcshareddata/swiftpm/configuration/mirrors.json`. openssl-spm is pinned to `4.0.2`, a tag that exists only in `tirls/openssl-spm` and downloads the identical `libssl.xcframework.zip` (same checksum) from that fork's `storage.4.0.1` release.
- `.github/workflows/ipatool-update.yml` runs weekly, pushes `ipatool/<sha>` when ipatool's main moves, builds it through `build.yml` (`workflow_call`) and opens a pull request with the result; merging it does not release, run Build App on `main` for that.
- `.github/workflows/download-checks.yml` runs `Resources/Scripts/check.downloads.sh` on pull requests to `main` and by hand.

## Architecture

### App Entry Point

`AppStorm/App/main.swift` — initializes logging (`LogManagerHandler`), configures the `ApplePackage` device identifier and starts the OTA installer on iOS. On iOS 26+, the main view switches to `NewMainView` (new `Tab` API); otherwise `MainView` is used.

### Backend Layer (`AppStorm/Backend/`)

- **AppStore/**: `AppStore` singleton manages accounts and device identifier. `AccountSessions` guards asynchronous results against login changes and serializes mutations for each login. `AuthenticationService` handles auth using ApplePackage's SAP-signed authenticator; `AddAccountView` retains the authenticator across verification-code attempts. On iOS device builds that ran `Resources/Scripts/build.ipatool.sh`, `IPATool` (ipatool linked as a Go c-archive, `ASSPP_IPATOOL` flag) handles sign-in, download resolution, version history and license acquisition instead; see `Resources/Document/IPATOOL_BRIDGE.md`. `StoreIssue` normalizes license and login errors for both engines. `AppPackageArchive` uses `VersionHistory` to load missing version IDs and retain matching metadata across refreshes.
- **Downloader/**: `Downloads` merges equivalent Store lookups via `DownloadResolutions`. `TransferQueue` limits active transfers to three across hosts and reserves Digger cache filenames per attempt. `DiggerTransport` configures Digger on first use. `DownloadTarget` selects records by account, region, app, platform and version. `PackageManifest` retains its original UUID and catalog-based path under `Documents/AppStorm/Packages/` even when the downloaded version differs.
- **Updates/**: `UpdateTracker` keeps the list in `Documents/Config/UpdateTracking`, keyed by bundle ID. `InstallationHistory` persists confirmed versions and pending OTA deliveries together. Users confirm installation in Tracked Apps or mark a download manually. Only a newly confirmed OTA upgrade can trigger opt-in cleanup. Protected history, legacy, in-use and different-source downloads are excluded. `UpdateCatalog` groups `StoreCatalogLookup` requests by region and platform in batches of up to 50 IDs. Launch checks all tracked apps. On foregrounding, failed checks can retry immediately and successful results are reused for an hour. Updates pin the catalog's `externalVersionID`.
- **Installer/**: iOS-only Vapor HTTPS server serving IPA files for OTA installation via `itms-services://` protocol. Serves `https://localhost.tirls.cn:<port>` (public DNS → 127.0.0.1) with a certificate from `LocalCertificateAuthority`, a per-device CA generated with swift-certificates on first use (keys in the device keychain, name-constrained to that host, server certificate renewed automatically). See `Resources/Document/LOCAL_CERTIFICATES.md`.
- **DeviceCTL/**: macOS-only device management via `devicectl` CLI. `DeviceManager` handles app installation to connected iOS devices.
- **LogManager.swift**: Thread-safe log singleton feeding `Settings/LogView`.

### Interface Layer (`AppStorm/Interface/`)

SwiftUI views organized by feature: Account, Search, Download, Installed (macOS only), Setting, Welcome. `MainView` uses `NavigationSplitView` sidebar on macOS and `TabView` on iOS.

### Key Patterns

- **Observation**: `AppStore`, `Downloads`, `Installer`, `DeviceManager`, `PackageManifest` all use `@Observable` (not legacy `ObservableObject`).
- **Persistence**: Custom `@PublishedPersist` / `@Persist` property wrappers (in `Extension/PublishedPersist.swift`) back properties to file storage (`Documents/Config/`) or Keychain. Accounts are stored in this device's Keychain (not iCloud-synced, after-first-unlock, this device only; synced items from older versions are moved on first read). Passwords are never stored: sign-in keeps only Apple's session, and an expired session means signing in again. Downloads and settings use file storage; download records keep the account's email and region without credentials.
- **Platform branching**: Heavy use of `#if os(macOS)` / `#if os(iOS)` / `#if canImport(UIKit)` for platform-specific code paths.
- **Singletons**: `AppStore.this`, `Downloads.this` are `@MainActor` singletons.
- **Localization**: English + Simplified Chinese (zh-Hans) via `.xcstrings` format in `AppStorm/App/`.

## Dependencies (SPM via Xcode)

- **ApplePackage** (remote) — App Store protocol, IPA handling
- **Vapor** — HTTPS server for iOS OTA installation
- **Digger** — Download manager with progress/speed tracking
- **Kingfisher** — Async image loading
- **ColorfulX** — Gradient animations (welcome screen)
- **KeychainAccess** — Keychain storage for accounts
- **AnyCodable** — Type-erased Codable values
- **ButtonKit** — Async button actions
- **swift-log** — Structured logging (`logger` global)

## Swift Code Style

- **Indentation**: 4 spaces. Opening brace on same line.
- **Naming**: PascalCase for types, camelCase for properties/methods. PascalCase filenames for types, `+` prefix for extension files.
- **Structure**: Early returns, guard statements for unwrapping, single responsibility per extension.
- **Modern Swift**: `@Observable` macro, `async/await`, `@MainActor`, opaque `some` types.
- **Memory**: `weak`/`unowned` references to break cycles, capture lists in closures.
