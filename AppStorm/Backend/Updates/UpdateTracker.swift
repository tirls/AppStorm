//
//  UpdateTracker.swift
//  AppStorm
//
//  The update list: apps installed on this device from App Storm, the version
//  installed, and the newest version the App Store offers in that region.
//

import ApplePackage
import Foundation

struct TrackedApp: Codable, Identifiable, Hashable {
    var id: String {
        bundleID
    }

    /// A device holds one copy of a bundle ID, so it is the list's key: a
    /// later install from another region or account replaces the entry.
    var bundleID: String
    /// Catalog details of the installed download, reused to request updates.
    var software: ApplePackage.Software
    var entityType: EntityType?
    var region: String
    /// The account that downloaded the installed copy. Only the email is kept,
    /// as in download records.
    var accountEmail: String
    var installedVersion: String
    var installedExternalVersionID: String?
    var installedAt: Date

    // Optional so that entries written before a field existed still decode.

    /// The newest release in `region`, from the last check.
    var latest: StoreCatalogLookup.Release?
    var checkedAt: Date?
    /// The last check found no such app for sale in `region`.
    var isUnavailable: Bool?
    /// A release the user chose to skip; newer releases show again.
    var ignoredExternalVersionID: String?

    var hasUpdate: Bool {
        guard let latest, latest.externalVersionID != ignoredExternalVersionID else { return false }
        return VersionOrder.isNewer(
            version: latest.version, externalVersionID: latest.externalVersionID,
            than: installedVersion, otherExternalVersionID: installedExternalVersionID,
        )
    }

    var isIgnoringLatest: Bool {
        guard let latest, let ignoredExternalVersionID else { return false }
        return latest.externalVersionID == ignoredExternalVersionID
    }
}

@Observable
@MainActor
final class UpdateTracker {
    static let this = UpdateTracker()

    @ObservationIgnored
    private var _apps = Persist<[TrackedApp]>(key: "UpdateTracking", defaultValue: [])

    var apps: [TrackedApp] {
        get {
            access(keyPath: \.apps)
            return _apps.wrappedValue
        }
        set {
            withMutation(keyPath: \.apps) {
                _apps.wrappedValue = newValue
            }
        }
    }

    @ObservationIgnored
    private var _removesOlderDownloads = Persist<Bool>(key: "UpdateRemovesOlderDownloads", defaultValue: false)

    /// After an update is installed, delete downloads of older versions of
    /// that app. Off by default so a working older copy is never lost.
    var removesOlderDownloads: Bool {
        get {
            access(keyPath: \.removesOlderDownloads)
            return _removesOlderDownloads.wrappedValue
        }
        set {
            withMutation(keyPath: \.removesOlderDownloads) {
                _removesOlderDownloads.wrappedValue = newValue
            }
        }
    }

    private(set) var isChecking = false
    private(set) var lastCheck: Date?
    private(set) var checkError: String?
    /// Why the last attempt to update an app failed, by bundle ID.
    private(set) var updateErrors: [String: String] = [:]
    /// Free apps whose update needs the account to acquire a license first.
    private(set) var licenseNeeded: Set<String> = []

    /// Checks on launch, and again on returning to the foreground once this
    /// much time has passed.
    private let foregroundCheckInterval: TimeInterval = 60 * 60

    private init() {}

    var sortedApps: [TrackedApp] {
        apps.sorted { $0.software.name.localizedStandardCompare($1.software.name) == .orderedAscending }
    }

    var availableUpdates: [TrackedApp] {
        sortedApps.filter(\.hasUpdate)
    }

    func tracked(bundleID: String) -> TrackedApp? {
        apps.first { $0.bundleID == bundleID }
    }

    // MARK: - The list

    /// Records that `manifest` was installed on this device.
    func record(_ manifest: PackageManifest) {
        guard let region = manifest.region else {
            logger.warning("update tracking: no region for \(manifest.package.software.bundleID)")
            return
        }
        let bundleID = manifest.package.software.bundleID
        var entry = TrackedApp(
            bundleID: bundleID,
            software: manifest.package.software,
            entityType: manifest.package.entityType,
            region: region,
            accountEmail: manifest.account.account.email,
            installedVersion: manifest.downloadedVersion,
            installedExternalVersionID: manifest.externalVersionID,
            installedAt: .init(),
        )
        if let existing = tracked(bundleID: bundleID), existing.region == region {
            entry.latest = existing.latest
            entry.checkedAt = existing.checkedAt
            entry.isUnavailable = existing.isUnavailable
            entry.ignoredExternalVersionID = existing.ignoredExternalVersionID
        }
        apps = apps.filter { $0.bundleID != bundleID } + [entry]
        updateErrors[bundleID] = nil
        licenseNeeded.remove(bundleID)
        logger.info("update tracking: recorded \(bundleID) \(entry.installedVersion)")

        if removesOlderDownloads {
            Downloads.this.removeOlderDownloads(than: manifest)
        }
        if entry.latest == nil {
            Task { await check([entry]) }
        }
    }

    func stopTracking(bundleID: String) {
        logger.info("update tracking: removed \(bundleID)")
        apps = apps.filter { $0.bundleID != bundleID }
        updateErrors[bundleID] = nil
        licenseNeeded.remove(bundleID)
    }

    func ignoreLatest(of app: TrackedApp) {
        modify(app.bundleID) { $0.ignoredExternalVersionID = $0.latest?.externalVersionID }
    }

    func stopIgnoring(_ app: TrackedApp) {
        modify(app.bundleID) { $0.ignoredExternalVersionID = nil }
    }

    private func modify(_ bundleID: String, _ body: (inout TrackedApp) -> Void) {
        guard let index = apps.firstIndex(where: { $0.bundleID == bundleID }) else { return }
        var app = apps[index]
        body(&app)
        apps[index] = app
    }

    // MARK: - Checking

    /// Called whenever the app becomes active.
    func checkIfNeeded() {
        guard !isChecking, !apps.isEmpty else { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < foregroundCheckInterval {
            return
        }
        Task { await checkForUpdates() }
    }

    func checkForUpdates() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        checkError = await check(apps)
        lastCheck = .init()
    }

    /// Looks up `targets` with one request per region and platform. Returns
    /// a description of the last failure, if any.
    @discardableResult
    private func check(_ targets: [TrackedApp]) async -> String? {
        struct Group: Hashable {
            var region: String
            var platform: EntityType
        }
        let groups = Dictionary(grouping: targets) { Group(region: $0.region, platform: $0.entityType ?? .iPhone) }
        var failure: String?
        for (group, members) in groups {
            do {
                let releases = try await StoreCatalogLookup.lookup(
                    appIDs: members.map(\.software.id),
                    region: group.region,
                    platform: group.platform,
                )
                let checked = Set(members.map(\.bundleID))
                let now = Date()
                // Re-read the list: it may have changed during the request.
                apps = apps.map { app in
                    guard checked.contains(app.bundleID), app.region == group.region else { return app }
                    var app = app
                    let release = releases[app.software.id]
                    app.latest = release
                    app.isUnavailable = release == nil
                    app.checkedAt = now
                    return app
                }
            } catch {
                logger.warning("update check failed for region \(group.region): \(StoreDiagnostics.errorSummary(error))")
                failure = error.localizedDescription
            }
        }
        let updates = apps.count(where: \.hasUpdate)
        logger.info("update check: \(targets.count) apps checked, \(updates) updates available")
        return failure
    }

    // MARK: - Updating

    enum UpdateError: LocalizedError {
        case noAccount(String)

        var errorDescription: String? {
            switch self {
            case let .noAccount(region):
                String(localized: "No account for region \(region). Add one in the Accounts page.")
            }
        }
    }

    /// The request for the latest release, once one was made.
    func updateDownload(for app: TrackedApp) -> PackageManifest? {
        guard let package = updatePackage(for: app) else { return nil }
        return Downloads.this.downloadRequest(forArchive: package)
    }

    /// The latest release, pinned to its version identifier so the download
    /// gets exactly the version the check found.
    private func updatePackage(for app: TrackedApp) -> AppStore.AppPackage? {
        guard let latest = app.latest else { return nil }
        var software = app.software
        software.version = latest.version
        software.releaseNotes = latest.releaseNotes
        if let releaseDate = latest.releaseDate {
            software.releaseDate = releaseDate
        }
        var package = AppStore.AppPackage(software: software, entityType: app.entityType)
        package.externalVersionID = latest.externalVersionID
        return package
    }

    /// The account that installed the app, else another for the same region.
    private func account(for app: TrackedApp) throws -> AppStore.UserAccount {
        let store = AppStore.this
        if let account = store.accounts.first(where: { $0.id == app.accountEmail }) {
            return account
        }
        if let account = store.eligibleAccounts(for: app.region).first {
            return account
        }
        throw UpdateError.noAccount(app.region)
    }

    func startUpdate(_ app: TrackedApp) async throws {
        guard let package = updatePackage(for: app), updateDownload(for: app) == nil else { return }
        updateErrors[app.bundleID] = nil
        licenseNeeded.remove(app.bundleID)
        do {
            let account = try account(for: app)
            logger.info("update tracking: downloading \(app.bundleID) \(package.software.version)")
            try await Downloads.this.startDownload(for: package, accountID: account.id)
        } catch {
            if error.isLicenseRequired, (app.software.price ?? 0) == 0 {
                licenseNeeded.insert(app.bundleID)
            }
            updateErrors[app.bundleID] = error.localizedDescription
            throw error
        }
    }

    func acquireLicenseAndUpdate(_ app: TrackedApp) async throws {
        guard let package = updatePackage(for: app) else { return }
        do {
            let account = try account(for: app)
            _ = try await AppStore.this.acquireLicense(accountID: account.id, package: package)
        } catch {
            updateErrors[app.bundleID] = error.localizedDescription
            throw error
        }
        try await startUpdate(app)
    }

    /// Requests every available update in turn; the downloads themselves run
    /// up to three at a time. Each still needs its own install confirmation.
    func updateAll() async {
        for app in availableUpdates where updateDownload(for: app) == nil {
            try? await startUpdate(app)
        }
    }
}
