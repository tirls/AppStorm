//
//  UpdateTracker.swift
//  AppStorm
//
//  The update list: apps installed on this device from App Storm, the version
//  installed, and the newest version the App Store offers in that region.
//

import ApplePackage
import Foundation

typealias TrackingHistory = InstallationHistory<ApplePackage.Software, EntityType>
typealias TrackedApp = TrackingHistory.App
typealias InstallationAttempt = TrackingHistory.Attempt

@Observable
@MainActor
final class UpdateTracker {
    static let this = UpdateTracker()

    private var history: TrackingHistory?
    var saveFailed = false

    var apps: [TrackedApp] { history?.apps ?? [] }
    var pending: [InstallationAttempt] { history?.pending ?? [] }

    var trackedCount: Int {
        Set(apps.map(\.bundleID) + pending.map(\.target.bundleID)).count
    }

    func isPendingInstallation(_ id: UUID) -> Bool {
        history == nil || pending.contains { $0.manifestID == id }
    }

    @ObservationIgnored
    private var _removesOlderDownloads = Persist<Bool>(key: "UpdateRemovesOlderDownloads", defaultValue: false)

    var removesOlderDownloads: Bool {
        get {
            access(keyPath: \.removesOlderDownloads)
            return _removesOlderDownloads.wrappedValue
        }
        set {
            withMutation(keyPath: \.removesOlderDownloads) {
                do {
                    try _removesOlderDownloads.setAndSave(newValue)
                } catch {
                    saveFailed = true
                }
            }
        }
    }

    private let catalog = UpdateCatalog()
    private var checksInFlight = 0
    private var checkedOnLaunch = false

    var isChecking: Bool { checksInFlight > 0 }
    var lastAttempt: Date? { apps.compactMap { $0.failedAt ?? $0.checkedAt }.max() }
    var hasCheckFailures: Bool { apps.contains { $0.failedAt != nil } }
    var allUpToDate: Bool {
        pending.isEmpty && !apps.isEmpty && apps.allSatisfy {
            $0.latest != nil && $0.checkedAt != nil && $0.failedAt == nil && !$0.isIgnoringLatest && !$0.hasUpdate
        }
    }

    struct UpdateAttempt: Equatable {
        let id = UUID()
        let request: LicenseRequest
        var issue: StoreIssue?
    }

    private var attempts: [String: UpdateAttempt] = [:]
    private var selectedLogins: [String: AccountLogin] = [:]

    private init() {
        do {
            history = try TrackingHistory(file: FileStorage().pathForKey("UpdateTracking"))
        } catch {
            saveFailed = true
            logger.error("Could not load update tracking. Preserving the existing file.")
        }
    }

    @discardableResult
    private func change(_ action: (inout TrackingHistory) throws -> Void) -> Bool {
        do {
            guard var next = history else { throw CocoaError(.fileReadUnknown) }
            try action(&next)
            history = next
            saveFailed = false
            return true
        } catch {
            saveFailed = true
            logger.error("Unable to save update tracking")
            return false
        }
    }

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

    private func attempt(for manifest: PackageManifest) -> InstallationAttempt {
        // An old conflicting manifest can still be installed by UUID. Do not
        // trust its requested build as evidence of the version delivered.
        let target = manifest.downloadTarget ?? DownloadTarget(package: manifest.downloadedPackage, account: manifest.account)
        return InstallationAttempt(
            manifestID: manifest.id, software: manifest.downloadedPackage.software,
            target: target, sourcePlatform: manifest.package.entityType
        )
    }

    func beginInstallation(_ manifest: PackageManifest) -> InstallationAttempt? {
        let attempt = attempt(for: manifest)
        guard change({ try $0.begin(attempt) }) else { return nil }
        return attempt
    }

    func delivered(_ attempt: InstallationAttempt) {
        change { try $0.delivered(attempt) }
    }

    func failed(_ attempt: InstallationAttempt) {
        change { try $0.failed(attempt) }
    }

    func confirm(_ attempt: InstallationAttempt) {
        var result: TrackingHistory.Confirmation?
        guard change({ result = try $0.confirm(attempt, cleanupEnabled: removesOlderDownloads) }),
              let result else { return }
        recorded(result.app)
        if let upgrade = result.cleanup {
            Downloads.this.removeOlderDownloads(after: upgrade.target, keeping: upgrade.manifestID)
        }
    }

    /// A manual correction establishes a baseline without authorizing deletion.
    func record(_ manifest: PackageManifest) {
        let attempt = attempt(for: manifest)
        var app: TrackedApp?
        guard change({ app = try $0.markInstalled(attempt) }), let app else { return }
        recorded(app)
    }

    private func recorded(_ entry: TrackedApp) {
        let bundleID = entry.bundleID
        catalog.invalidate(bundleID: bundleID)
        attempts[bundleID] = nil
        selectedLogins[bundleID] = nil
        logger.info("update tracking: recorded \(bundleID) \(entry.installedVersion)")

        if entry.catalogEntry.needsCheck(at: Date()) {
            Task { [entry] in
                guard tracked(bundleID: bundleID)?.installedAt == entry.installedAt else { return }
                await check([entry])
            }
        }
    }

    func stopTracking(bundleID: String) {
        guard change({ try $0.stopTracking(bundleID: bundleID) }) else { return }
        catalog.invalidate(bundleID: bundleID)
        logger.info("update tracking: removed \(bundleID)")
        attempts[bundleID] = nil
        selectedLogins[bundleID] = nil
    }

    func ignoreLatest(of app: TrackedApp) {
        modify(app.bundleID) { current in
            guard current.catalogTarget == app.catalogTarget, current.latest == app.latest else { return }
            current.ignoredExternalVersionID = app.latest?.externalVersionID
        }
    }

    func stopIgnoring(_ app: TrackedApp) {
        modify(app.bundleID) { $0.ignoredExternalVersionID = nil }
    }

    private func modify(_ bundleID: String, _ body: (inout TrackedApp) -> Void) {
        guard let index = apps.firstIndex(where: { $0.bundleID == bundleID }) else { return }
        var app = apps[index]
        body(&app)
        if change({ try $0.updateCatalog([app]) }) { attempts[bundleID] = nil }
    }

    // MARK: - Checking

    /// Refresh everything at launch. A failed batch does not put those apps
    /// on the one-hour cooldown for successful results.
    func checkIfNeeded() {
        guard !isChecking, !apps.isEmpty else { return }
        Task {
            guard !isChecking else { return }
            let now = Date()
            let targets = checkedOnLaunch ? apps.filter { $0.catalogEntry.needsCheck(at: now) } : apps
            checkedOnLaunch = true
            await check(targets)
        }
    }

    func checkForUpdates() async {
        await check(apps)
    }

    private func check(_ targets: [TrackedApp]) async {
        guard !targets.isEmpty else { return }
        checksInFlight += 1
        defer { checksInFlight -= 1 }
        await catalog.check(targets.map(\.catalogEntry), fetch: StoreCatalogLookup.fetch) { batch in
            let updates = Dictionary(uniqueKeysWithValues: batch.map { ($0.target, $0) })
            // Read the list again after each request. Preserve user decisions
            // made while it was running, including ignores and removals.
            let refreshed = apps.compactMap { app -> TrackedApp? in
                guard let result = updates[app.catalogTarget] else { return nil }
                if app.latest?.externalVersionID != result.latest?.externalVersionID || app.latest?.version != result.latest?.version {
                    attempts[app.bundleID] = nil
                }
                var current = app
                current.apply(result)
                return current
            }
            if !refreshed.isEmpty { change { try $0.updateCatalog(refreshed) } }
            let failures = batch.count(where: { $0.failedAt != nil })
            if failures > 0 { logger.warning("update check failed for \(failures) apps in batch") }
        }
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
        guard let account = account(for: app), let package = updatePackage(for: app) else { return nil }
        return Downloads.this.downloadRequest(for: package, account: account)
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

    /// Never silently substitute a different account, including when the
    /// original email still exists but belongs to another storefront.
    func account(for app: TrackedApp) -> AppStore.UserAccount? {
        let eligible = AppStore.this.eligibleAccounts(for: app.region)
        let email = selectedLogins[app.bundleID]?.accountID ?? app.accountEmail
        return eligible.first { $0.id == email }
    }

    func selectAccount(_ id: String, for app: TrackedApp) {
        guard let login = AppStore.this.login(for: id) else { return }
        selectedLogins[app.bundleID] = login
        attempts[app.bundleID] = nil
    }

    private func request(for app: TrackedApp) -> LicenseRequest? {
        guard app.hasUpdate, let account = account(for: app), let package = updatePackage(for: app) else { return nil }
        return AppStore.this.licenseRequest(for: account, package: package)
    }

    func attempt(for app: TrackedApp) -> UpdateAttempt? {
        guard let attempt = attempts[app.bundleID], attempt.request == request(for: app) else { return nil }
        return attempt
    }

    func startUpdate(_ app: TrackedApp, confirming prompt: UpdateAttempt? = nil) async throws {
        let bundleID = app.bundleID
        guard canStartUpdate(app), let package = updatePackage(for: app),
              let request = request(for: app), let current = tracked(bundleID: bundleID),
              self.request(for: current) == request else { return }
        if let prompt {
            guard prompt == attempt(for: app), prompt.issue?.canAcquireLicense(price: request.price) == true else { return }
        }

        let attempt = UpdateAttempt(request: request)
        attempts[bundleID] = attempt
        // Re-read the row after each suspension. A replacement attempt invalidates
        // even a prompt for a build the user subsequently selected again.
        let selection: @MainActor () -> LicenseRequest? = { [weak self] in
            guard let self, self.attempts[bundleID]?.id == attempt.id,
                  let current = self.tracked(bundleID: bundleID) else { return nil }
            return self.request(for: current)
        }
        let download: @MainActor (LicenseRequest) async throws -> Void = { target in
            try await Downloads.this.startDownload(
                for: package, login: target.login, region: target.target.region,
                stillSelected: { selection() == target }
            )
        }

        do {
            if prompt != nil {
                try await AppStore.this.acquireLicense(request, package: package, selection: selection, retry: download)
            } else {
                try await download(request)
            }
            if attempts[bundleID]?.id == attempt.id { attempts[bundleID] = nil }
        } catch {
            guard attempts[bundleID]?.id == attempt.id else { return }
            guard selection() == request, !(error is CancellationError) else {
                attempts[bundleID] = nil
                return
            }
            attempts[bundleID]?.issue = StoreIssue(error)
            throw error
        }
    }

    func canStartUpdate(_ app: TrackedApp) -> Bool {
        guard let account = account(for: app), !AppStore.this.needsSignIn(account) else { return false }
        if let attempt = attempt(for: app), attempt.issue == nil { return false }
        return updateDownload(for: app) == nil
    }

    /// Requests every available update in turn. A missing account requires
    /// an explicit choice on the row before it can join a batch.
    func updateAll() async {
        for app in availableUpdates where canStartUpdate(app) {
            try? await startUpdate(app)
        }
    }
}
