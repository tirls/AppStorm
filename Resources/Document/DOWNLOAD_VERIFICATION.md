# Download and update verification

[Specification and acceptance criteria](https://github.com/tirls/AppStorm/issues/3)

## Automated checks

Run from the repository root on macOS with Xcode selected. The script uses temporary directories and synthetic accounts. It does not require a Store login.

```bash
bash Resources/Scripts/check.downloads.sh
```

For integration coverage, build the Debug macOS app in the workspace first. Point `derived` to its DerivedData directory if more than one checkout exists.

```bash
derived=$(echo "$HOME"/Library/Developer/Xcode/DerivedData/AppStorm-*)
bash Resources/Scripts/check.manifests.sh "$derived"
/usr/bin/python3 Resources/Tests/DiggerChecks.py "$derived/SourcePackages/checkouts/Digger"
```

The manifest checks use the workspace's ApplePackage models and disposable files. The Digger checks verify the pinned revision and use a loopback server with a temporary home. To include the loopback checks in the first script, set `DIGGER_CHECKOUT` to the same Digger checkout.

| Behavior | Coverage |
| --- | --- |
| OTA delivery and confirmation | Complete, overlapping, partial and out-of-order responses, failed attempts, file changes, stale confirmations, restart, migration and failed writes |
| Store and version history | Re-login, stale errors, explicit free-license confirmation, one retry on the selected build, sparse metadata, cancellation and refresh |
| Catalog checks | Partial batch success, omitted and malformed offers, stale replies, retry timing, ignored builds |
| Downloads | Account and platform selection, concurrent lookups, retention, multiple waiters, queue cancellation, finalization, late callbacks and a global limit of three |
| Files and transport | Original paths, missing files, protected history, active readers, retries, collisions, interrupted responses and stale cache entries |
| Archive browsing and search reset | Implicit and explicit ZIP directories, duplicate paths, filtering, symlinks and clearing only the four search preferences |

## Simulator acceptance for PR #18

On 2026-12-22, all three reported defects passed focused regression on an isolated iPhone 17 simulator running iOS 27.2. The Debug build used the app's normal services. AXe and simctl targeted the simulator by UDID in the background. Only the archive data was synthetic. Run the reset case last on a disposable simulator.

| Case | Steps | Observed result |
| --- | --- | --- |
| Version history without an account | Search for GitHub while signed out, open a product and tap its version. Repeat in another storefront. | The page named the missing account's region and directed the user to Accounts. Verified US in English and Simplified Chinese, and AU in English. |
| ZIP without directory records | Open Content Viewer on a completed sample containing only `Payload/Notes.app/Info.plist` and `Payload/Notes.app/Notes`. Repeat with both directory records appended. | Payload and Notes.app each appeared once. Both files were reachable. Info.plist extracted and opened for preview. Counts reflected the current folder in both languages. |
| Search state after reset | Save a query, results, recent searches and a non-default AU region. Cancel reset, then confirm it in Settings. Relaunch twice and focus Search. | Cancel preserved the preferences. After confirmation both launches showed the default US region, no query, no recent suggestions and no cached results. Downloads were also empty. |

The earlier exploratory run on `0bcdec8` recorded 57 passes, 2 failures and 18 blocked or out-of-scope cases. A second pass split overlapping scenarios into 44 checks, with 43 passes and one additional failure. The table above retests those three failures only. The counts from the two rounds overlap.

The earlier runs exercised public Store search, a 51-item catalog lookup, Digger transfers on loopback and the app's OTA server with a local client. A separate temporary build simulated account and license responses, offline search, malformed catalog data, delayed replies and competing confirmations. These simulations did not involve purchases or device installation.

## Physical device acceptance

**Status on 2026-12-22** — The following checks remain unverified on hardware. The simulator runs did not establish certificate trust, install an IPA through iOS, or exercise real Store sign-in and license acquisition.

Use disposable downloads and an authorized test account on a device set up for OTA. Record the device OS, build, result and any unexpected state. Keep account identifiers, asset URLs and credentials out of reports.

- [ ] Start with a manually confirmed older build. Keep automatic cleanup off. Deliver a newer IPA, close the sheet, then restart App Storm. Tracked Apps should show both the prior confirmed version and the pending delivery.
- [ ] Choose Later, return, then choose Installation Failed. The prior version and IPA should remain. Repeat with an interrupted transfer. No partial transfer should create a pending installation.
- [ ] Verify installation on the device before choosing Confirm Installation. Check that the confirmed version advances once, survives restart and does not delete a file with cleanup off.
- [ ] Repeat with cleanup on and a newer build. Check the older ordinary download is removed only after confirmation. Keep historical, other-account, other-region, other-platform and in-use samples. Verify manual marking, reinstalling and downgrading do not clean up downloads.
- [ ] Check free-license prompts, account switching and single retry against the real Store. Check pausing or deleting a download while a Mac is waiting to install on a connected device.
