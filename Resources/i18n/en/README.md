<p align="center">
  <img src="../../../AppStorm/App/Assets.xcassets/AppIcon.appiconset/appstorm_512.png" width="128" height="128" alt="App Storm icon">
</p>

<h1 align="center">App Storm</h1>

<p align="center">
  <b>Multi-account, multi-region iOS app &amp; IPA client.</b><br>
  Search any storefront, claim free apps, download Apple-signed IPAs and older versions.
</p>

<p align="center">
  <a href="https://github.com/tirls/AppStorm/releases/latest"><img src="https://img.shields.io/github/v/release/tirls/AppStorm?label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/iOS-17.0%2B-blue" alt="iOS 17.0+">
  <a href="../../../LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

<p align="center">
  <a href="../../../README.md">简体中文</a> · English
</p>

---

## Background

The original [Asspp](https://github.com/Lakr233/Asspp) is no longer maintained, and ongoing changes to Apple's App Store sign-in and device attestation checks broke older protocol implementations. Meanwhile, [ipatool](https://github.com/majd/ipatool) continues to track and support the latest Store protocol.

**App Storm** is a fresh, independent open-source project that combines **Asspp's iOS client experience** with **ipatool's actively maintained Store engine** for long-term maintenance.

> App Storm is an independent app (Bundle ID: `io.github.tirls.AppStorm`). Please report issues in this repository rather than to upstream Asspp or ipatool repositories.

## Features

- **Every region**: search the US, Japan, China or any other App Store region without touching the Apple ID signed in on your device.
- **Multiple accounts**: add as many Apple IDs as you like; App Storm automatically picks the account matching the storefront you browse.
- **Free app licenses**: claim free apps your account does not own yet, including accepting updated App Store terms.
- **Signed IPAs**: download original, Apple-signed IPAs for archival backup or sideloading.
- **Older versions**: list previous versions of an app and download the exact build you need.
- **On-device install**: install downloaded IPAs straight from App Storm through a local HTTPS install server.
- **Bilingual UI & modern icons**: full Simplified Chinese and English support, with Light, Dark, Tinted, and Liquid Glass icons.

## Install

### SideStore source (recommended)

In SideStore, open **Sources → +** and add:

```
https://github.com/tirls/AppStorm/releases/latest/download/sidestore.json
```

Then install **App Storm** from that source. SideStore offers each new release as an update. AltStore accepts the same source.

### IPA

Download [AppStorm.ipa](https://github.com/tirls/AppStorm/releases/latest/download/AppStorm.ipa) (every release is on [Releases](https://github.com/tirls/AppStorm/releases)) and sign it with SideStore, AltStore, TrollStore or any other signing tool. The IPA is unsigned.

## Getting started

### 1. Apple components

The first sign-in reads Apple components needed for App Store device attestation from Apple's macOS restore image (several hundred MB of transfer; App Storm shows transferred bytes and speed). To fetch them ahead of time on Wi-Fi, open **Settings → Apple Components → Download Now** before adding an account. The cached components take about 78 MB and are re-fetched automatically if iOS purges caches.

### 2. Trusting the install certificate

App Storm installs IPAs through a local HTTPS server at `localhost.tirls.cn` (public DNS points to `127.0.0.1`). iOS only installs from an HTTPS server with a trusted certificate, so trust App Storm's locally generated CA once:

1. In App Storm, open **Settings → Install Certificate**, then install the downloaded profile in iOS **Settings**.
2. In iOS **Settings → General → About → Certificate Trust Settings**, enable full trust for **App Storm Local CA &lt;date&gt;** (App Storm Settings shows the exact name).

The certificate is generated on your device, its private key never leaves your keychain, and a name constraint restricts it to `localhost.tirls.cn`. See [LOCAL_CERTIFICATES.md](../../../Resources/Document/LOCAL_CERTIFICATES.md).

### 3. Moving from Asspp (optional)

App Storm uses its own Bundle ID (`io.github.tirls.AppStorm`) and installs cleanly alongside Asspp. If you want to carry over your previous device identity:

1. In Asspp Settings, copy your **Device GUID** and export any IPAs you want to keep.
2. In App Storm, open **Settings → Edit Device GUID** and paste the GUID, then add your accounts and trust App Storm's local certificate.

## How it works

| Part | Handled by |
|---|---|
| Sign-in, licenses, download links, version history | [ipatool](https://github.com/majd/ipatool), built into the app as a Go library (`IPAToolBridge/`). It runs Apple's AppleMediaServices code in the [Unicorn](https://github.com/unicorn-engine/unicorn) emulator to produce the device attestation required by the App Store. |
| Search and app details | Apple's public iTunes Search / Lookup API. No account is required. |
| Downloading, resuming, writing the license (`sinf`) and metadata into the IPA | App Storm client layer (based on Asspp and [ApplePackage](https://github.com/Lakr233/ApplePackage)). |
| On-device installation | A local HTTPS server with an on-device CA and `itms-services://` manifest. |

More details: [IPATOOL_BRIDGE.md](../../../Resources/Document/IPATOOL_BRIDGE.md).

## Releases

- Pushes do not trigger builds. To release, run **Build App** by hand in GitHub Actions on `main`; it publishes a release with `AppStorm.ipa` and `sidestore.json`. Pull requests to `main` are built automatically.
- The base version lives in `Configuration/Version.xcconfig`, and every commit on `main` increments the patch number, so releases skip numbers when several commits land between them. **Settings → About** displays the version, build number, and pinned ipatool revision.
- A weekly workflow checks `majd/ipatool` for updates and opens a pull request with the build result.

## Building

Requires macOS with Xcode, Go, and CMake:

```bash
cp Configuration/Developer.xcconfig.template Configuration/Developer.xcconfig   # set your Team ID
./Resources/Scripts/build.ipatool.sh                                             # build the ipatool library
open AppStorm.xcworkspace
```

CI builds the release IPA with `Resources/Scripts/compile.release.mobile.ci.sh`. The macOS target still compiles but is not released yet because the ipatool engine is iOS-only.

## Please note & Disclaimer

- **Use a secondary Apple ID.** If Apple disables an account, it could in theory cause an unremovable Activation Lock. No case is confirmed, but there is no guarantee.
- **Keep your Device GUID private.** Treat it like a password.
- **App Store protocol changes.** App Storm relies on `ipatool` to keep up with App Store protocol changes; if Apple modifies the protocol again, App Storm can only follow once `ipatool` does.

> This project is intended for educational, research, and personal backup purposes only. **App Storm is an independent open-source project and is not affiliated with, endorsed by, or sponsored by Apple Inc.** "App Store", "iOS", and "Apple ID" are trademarks of Apple Inc. Use at your own risk.

## Credits

- [Asspp](https://github.com/Lakr233/Asspp) and [ApplePackage](https://github.com/Lakr233/ApplePackage) by [Lakr Aream](https://github.com/Lakr233)
- [ipatool](https://github.com/majd/ipatool) by Majd Alfhaily
- [Unicorn](https://github.com/unicorn-engine/unicorn), using the TCI interpreter build from [Naville/unicorn](https://github.com/Naville/unicorn)

## License

App Storm's source code is released under the [MIT License](../../../LICENSE), retaining the original copyright notices from Asspp and ipatool.

Prebuilt IPA releases also bundle third-party components, including **ipatool** (MIT) and **Unicorn** (GPL-2.0). See [THIRD_PARTY_LICENSES.md](../../../THIRD_PARTY_LICENSES.md) for details.
