<p align="center">
  <img src="../../../AppStorm/App/Assets.xcassets/AppIcon.appiconset/appstorm_512.png" width="128" height="128" alt="App Storm">
</p>

<h1 align="center">App Storm</h1>

<p align="center">
  A multi-account, multi-region App Store client for iOS — search across storefronts, claim free apps, and download Apple-signed IPAs and older versions.
</p>

<p align="center">
  <a href="https://github.com/tirls/AppStorm/releases/latest"><img src="https://img.shields.io/github/v/release/tirls/AppStorm?label=release" alt="release"></a>
  <img src="https://img.shields.io/badge/iOS-17.0%2B-blue" alt="iOS 17.0+">
  <a href="../../../LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT"></a>
</p>

<p align="center">
  <a href="../../../README.md">简体中文</a> · English
</p>

---

After [Asspp](https://github.com/Lakr233/Asspp) stopped being maintained, Apple tightened App Store sign-in and device attestation, leaving older implementations unusable. [ipatool](https://github.com/majd/ipatool) still tracks the current protocol, so App Storm wires its core into Asspp's iOS interface and maintains it as an independent project.

Its Bundle ID is `io.github.tirls.AppStorm`, separate from the original Asspp. Report issues here rather than to upstream Asspp or ipatool.

## Features

- Search the US, Japan, China, or any other App Store region without changing the Apple ID signed in on your device
- Manage multiple accounts across regions; App Storm automatically picks the account matching the storefront you browse
- Claim licenses for free apps your account does not own yet, including accepting updated App Store terms in-app
- Download original, Apple-signed IPAs, and look up or fetch specific older versions
- Install downloaded IPAs directly on-device via a local HTTPS server
- Simplified Chinese and English UI, with Light, Dark, Tinted, and Liquid Glass app icons

## Install

The recommended option is adding the SideStore source (AltStore supports it too), which notifies you on new releases:

```text
https://github.com/tirls/AppStorm/releases/latest/download/sidestore.json
```

You can also visit [Releases](https://github.com/tirls/AppStorm/releases) or download the unsigned [AppStorm.ipa](https://github.com/tirls/AppStorm/releases/latest/download/AppStorm.ipa) directly and sign it with SideStore, AltStore, TrollStore, or another signing tool.

## Initial setup

### Apple components

On first sign-in, App Storm fetches the components needed for device attestation on demand from Apple's official macOS restore image. That transfers a few hundred MB (the UI shows live bytes and speed) and caches around 78 MB locally.

If you prefer to download them ahead of time on Wi-Fi, open **Settings → Apple Components → Download Now**. If iOS later clears the cache, App Storm re-fetches them automatically when needed.

### Local certificate

On-device installation relies on a local HTTPS server at `localhost.tirls.cn` (public DNS resolves to `127.0.0.1`). iOS only accepts HTTPS install manifests signed by a trusted certificate, so trust the local CA once:

1. In App Storm, open **Settings → Install Certificate**, then install the profile in iOS **Settings**.
2. Go to **Settings → General → About → Certificate Trust Settings** and enable trust for `App Storm Local CA <date>` (check App Storm Settings for the exact name).

The certificate is generated on-device, its private key stays in the keychain, and it is scoped strictly to `localhost.tirls.cn`. See [LOCAL_CERTIFICATES.md](../../../Resources/Document/LOCAL_CERTIFICATES.md) for details.

### Moving from Asspp (optional)

Because the Bundle IDs differ, both apps can stay installed side by side. To keep your existing device identity, copy the **Device GUID** from Asspp Settings (and export any downloaded IPAs you want to keep), paste it under **Settings → Edit Device GUID** in App Storm, then sign in again and trust the new certificate.

## How it works

- Sign-in, license acquisition, download link resolution, and version history are handled by [ipatool](https://github.com/majd/ipatool) embedded as a Go static library (`IPAToolBridge/`). It runs AppleMediaServices in [Unicorn](https://github.com/unicorn-engine/unicorn) for device attestation; see [IPATOOL_BRIDGE.md](../../../Resources/Document/IPATOOL_BRIDGE.md) for bridge details.
- Store search and app metadata hit Apple's public iTunes Search / Lookup API directly and require no sign-in.
- Download management, resuming, and writing `sinf` and metadata reuse Asspp and [ApplePackage](https://github.com/Lakr233/ApplePackage).
- On-device installation uses a local HTTPS server backed by the on-device CA and an `itms-services://` manifest.

## Build & release

### Building locally

Requires macOS with Xcode, Go, and CMake:

```bash
cp Configuration/Developer.xcconfig.template Configuration/Developer.xcconfig   # set your Team ID
./Resources/Scripts/build.ipatool.sh                                            # build the ipatool static library
open AppStorm.xcworkspace
```

### CI and versioning

- Regular pushes do not trigger builds; pull requests to `main` run build checks automatically.
- Releases are triggered manually from GitHub Actions by running **Build App** on `main` (via `Resources/Scripts/compile.release.mobile.ci.sh`), producing `AppStorm.ipa` and `sidestore.json`.
- The base version is defined in `Configuration/Version.xcconfig`, and each commit on `main` increments the patch number. **Settings → About** shows the version, build number, and pinned ipatool commit.
- A weekly workflow checks `majd/ipatool` for updates and opens a PR with build checks when new commits land.
- The macOS target still compiles, but no macOS builds are published yet since the ipatool engine currently targets iOS only.

## Notes

- Use a secondary Apple ID. If Apple disables an account, it could in theory affect Activation Lock; no confirmed case exists, but there is no guarantee.
- Keep your Device GUID private — treat it like account credentials.
- Protocol support depends on `ipatool`; if Apple changes App Store APIs, App Storm can only update after upstream adapts.

This project is for educational, research, and personal app backup purposes only, and is not affiliated with Apple Inc. "App Store", "iOS", and "Apple ID" are trademarks of Apple Inc. Use at your own risk.

## Credits & license

Thanks to [Lakr Aream](https://github.com/Lakr233) for [Asspp](https://github.com/Lakr233/Asspp) and [ApplePackage](https://github.com/Lakr233/ApplePackage), Majd Alfhaily for [ipatool](https://github.com/majd/ipatool), and [Unicorn](https://github.com/unicorn-engine/unicorn) (using the TCI interpreter fork at [Naville/unicorn](https://github.com/Naville/unicorn)).

Source code is licensed under the [MIT License](../../../LICENSE), keeping the copyright notices from Asspp and ipatool. Prebuilt IPA releases statically include ipatool (MIT) and Unicorn (GPL-2.0); see [THIRD_PARTY_LICENSES.md](../../../THIRD_PARTY_LICENSES.md) for full notices and build details.
