import Foundation

@main
enum InstallationChecks {
    enum Platform: String, Codable { case iPhone, iPad }
    struct Software: Codable, Hashable, Identifiable {
        var id: Int64 = 123

        enum CodingKeys: String, CodingKey { case id = "trackId" }
    }
    typealias History = InstallationHistory<Software, Platform>

    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        try deliveryAwaitsConfirmation(directory.appendingPathComponent("first"))
        try legacyChecksSurviveDelivery(directory.appendingPathComponent("legacyChecksSurviveDelivery"))
        try confirmationCommitsOnce(directory.appendingPathComponent("confirmationCommitsOnce"))
        try failureKeepsPreviousAccount(directory.appendingPathComponent("failureKeepsPreviousAccount"))
        try supersededAttempt(directory.appendingPathComponent("supersededAttempt"))
        try stopTrackingDuringTransfer(directory.appendingPathComponent("stopTrackingDuringTransfer"))
        try manualCorrectionInvalidatesTransfer(directory.appendingPathComponent("manualCorrectionInvalidatesTransfer"))
        try failedSaveIsRecoverable(directory.appendingPathComponent("failedSaveIsRecoverable"))
        try confirmationPreservesCatalogForSameTarget(directory.appendingPathComponent("confirmationPreservesCatalogForSameTarget"))
        try onlyConfirmedUpgradeCanAuthorizeCleanup(directory.appendingPathComponent("onlyConfirmedUpgradeCanAuthorizeCleanup"))
        try legacyRecordNeverAuthorizesCleanup(directory.appendingPathComponent("legacyRecordNeverAuthorizesCleanup"))
        try missingPlatformIsNotCleanupEvidence(directory.appendingPathComponent("missingPlatformIsNotCleanupEvidence"))
        print("Installation confirmation checks passed.")
    }

    static func build(_ id: String, account: String = "first@example.com") -> History.Attempt {
        .init(manifestID: UUID(), software: Software(), target: DownloadTarget(
            accountID: account, region: "US", bundleID: "com.example.test", appID: 123,
            platform: "iPhone", version: "1.0", externalVersionID: id
        ), sourcePlatform: .iPhone)
    }

    static func deliveryAwaitsConfirmation(_ file: URL) throws {
        var history = try History(file: file)
        let attempt = build("100")
        try history.begin(attempt)
        precondition(history.pending.isEmpty)
        try history.delivered(attempt)
        let reopened = try History(file: file)
        precondition(reopened.apps.isEmpty && reopened.pending.map(\.id) == [attempt.id])
        precondition(reopened.pending.first?.target.externalVersionID == "100")
    }

    static func legacyChecksSurviveDelivery(_ file: URL) throws {
        let oldList = """
        [{"bundleID":"com.example.test","software":{"trackId":123,"bundleId":"com.example.test","trackName":"Example","version":"1.0"},"region":"JP",
          "accountEmail":"legacy@example.com","installedVersion":"1.0",
          "installedExternalVersionID":"100","installedAt":0,
          "latest":{"version":"1.0","externalVersionID":"101"}}]
        """
        try Data(oldList.utf8).write(to: file)
        var history = try History(file: file)
        let attempt = build("102")
        try history.begin(attempt)
        try history.delivered(attempt)
        for _ in 0 ..< 2 {
            let reopened = try History(file: file)
            let app = reopened.apps[0]
            precondition(app.isLegacy && app.hasUpdate && app.catalogTarget.platform == "iPhone")
            precondition(app.accountEmail == "legacy@example.com" && app.region == "JP")
            precondition(reopened.pending.first?.target == attempt.target)
        }
    }

    static func confirmationCommitsOnce(_ file: URL) throws {
        var history = try History(file: file)
        let attempt = build("101")
        try history.begin(attempt)
        try history.delivered(attempt)
        let confirmed = try history.confirm(attempt)?.app
        precondition(confirmed?.installedExternalVersionID == "101" && confirmed?.isLegacy == false)
        var reopened = try History(file: file)
        let duplicate = try reopened.confirm(attempt)
        precondition(duplicate == nil && reopened.pending.isEmpty && reopened.apps == [confirmed!])
    }

    static func failureKeepsPreviousAccount(_ file: URL) throws {
        var history = try History(file: file)
        let original = build("100")
        try history.begin(original)
        try history.delivered(original)
        let confirmed = try history.confirm(original)!.app
        let replacement = build("101", account: "second@example.com")
        try history.begin(replacement)
        try history.delivered(replacement)
        var reopened = try History(file: file)
        precondition(reopened.apps == [confirmed] && reopened.pending.first?.target == replacement.target)
        try reopened.failed(replacement)
        try reopened.delivered(replacement)
        let afterFailure = try History(file: file)
        precondition(afterFailure.apps == [confirmed] && afterFailure.pending.isEmpty)
    }

    static func supersededAttempt(_ file: URL) throws {
        var history = try History(file: file)
        let old = build("100")
        try history.begin(old)
        try history.delivered(old)
        let current = build("101")
        try history.begin(current)
        try history.delivered(old)
        let stale = try history.confirm(old)
        precondition(stale == nil && history.apps.isEmpty && history.pending.isEmpty)
        try history.delivered(current)
        try history.failed(old)
        let reopened = try History(file: file)
        precondition(reopened.pending.map(\.id) == [current.id])
    }

    static func stopTrackingDuringTransfer(_ file: URL) throws {
        var history = try History(file: file)
        let old = build("100")
        let current = build("101")
        try history.begin(old)
        try history.delivered(old)
        _ = try history.confirm(old)
        try history.begin(current)
        try history.stopTracking(bundleID: old.target.bundleID)
        try history.delivered(current)
        let reopened = try History(file: file)
        precondition(reopened.apps.isEmpty && reopened.pending.isEmpty)
    }

    static func manualCorrectionInvalidatesTransfer(_ file: URL) throws {
        var history = try History(file: file)
        let first = build("100")
        let corrected = build("101")
        try history.begin(first)
        try history.delivered(first)
        _ = try history.markInstalled(corrected)
        let stale = try history.confirm(first)
        precondition(stale == nil)
        let later = build("102")
        try history.begin(later)
        _ = try history.markInstalled(first)
        try history.delivered(later)
        let reopened = try History(file: file)
        precondition(reopened.pending.isEmpty && reopened.apps.first?.installedExternalVersionID == "100")
    }

    static func failedSaveIsRecoverable(_ file: URL) throws {
        var history = try History(file: file)
        let original = build("100")
        _ = try history.markInstalled(original)
        let next = build("101")
        try history.begin(next)
        try history.delivered(next)
        let backup = file.appendingPathExtension("saved")
        try FileManager.default.moveItem(at: file, to: backup)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        do {
            _ = try history.confirm(next, cleanupEnabled: true)
            fatalError("Confirmation must report the failed write")
        } catch is CocoaError {}
        precondition(history.pending.first?.id == next.id && history.apps.first?.installedExternalVersionID == "100")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: backup, to: file)
        var reopened = try History(file: file)
        let confirmed = try reopened.confirm(next)?.app
        precondition(confirmed?.installedExternalVersionID == "101")
    }

    static func confirmationPreservesCatalogForSameTarget(_ file: URL) throws {
        var history = try History(file: file)
        var current = try history.markInstalled(build("100"))
        current.latest = CatalogRelease(version: "1.0", externalVersionID: "101")
        try history.updateCatalog([current])
        let next = build("101")
        try history.begin(next)
        try history.delivered(next)
        precondition(history.apps[0].hasUpdate)
        let confirmed = try history.confirm(next)!.app
        precondition(confirmed.latest == current.latest && !confirmed.hasUpdate)
        var tablet = next.target
        tablet.platform = "iPad"
        let switched = try history.markInstalled(.init(manifestID: UUID(), software: Software(), target: tablet, sourcePlatform: .iPad))
        precondition(switched.latest == nil)
    }

    static func onlyConfirmedUpgradeCanAuthorizeCleanup(_ file: URL) throws {
        var history = try History(file: file)
        func delivered(_ attempt: History.Attempt, enabled: Bool = true) throws -> UUID? {
            try history.begin(attempt)
            try history.delivered(attempt)
            return try history.confirm(attempt, cleanupEnabled: enabled)?.cleanup?.manifestID
        }
        let first = try delivered(build("100"))
        let disabled = try delivered(build("101"), enabled: false)
        let reinstall = try delivered(build("101"))
        let downgrade = try delivered(build("100"))
        precondition([first, disabled, reinstall, downgrade].allSatisfy { $0 == nil })
        let upgrade = build("101")
        let allowed = try delivered(upgrade)
        precondition(allowed == upgrade.manifestID)
        let repeated = try history.confirm(upgrade, cleanupEnabled: true)
        precondition(repeated == nil)
        let accountChanged = try delivered(build("102", account: "second@example.com"))
        precondition(accountChanged == nil)
    }

    static func legacyRecordNeverAuthorizesCleanup(_ file: URL) throws {
        let oldList = """
        [{"bundleID":"com.example.test","software":{"trackId":123},"region":"US","entityType":"iPhone",
          "accountEmail":"first@example.com","installedVersion":"1.0",
          "installedExternalVersionID":"100","installedAt":0}]
        """
        try Data(oldList.utf8).write(to: file)
        var history = try History(file: file)
        let upgrade = build("101")
        try history.begin(upgrade)
        try history.delivered(upgrade)
        var reopened = try History(file: file)
        let confirmation = try reopened.confirm(upgrade, cleanupEnabled: true)
        precondition(confirmation?.app.installedExternalVersionID == "101" && confirmation?.cleanup == nil)
    }

    static func missingPlatformIsNotCleanupEvidence(_ file: URL) throws {
        var history = try History(file: file)
        let oldDownload = build("100")
        let legacy = History.Attempt(
            manifestID: oldDownload.manifestID, software: Software(),
            target: oldDownload.target, sourcePlatform: nil
        )
        let manual = try history.markInstalled(legacy)
        precondition(manual.catalogTarget.platform == "iPhone")
        let upgrade = build("101")
        try history.begin(upgrade)
        try history.delivered(upgrade)
        let confirmation = try history.confirm(upgrade, cleanupEnabled: true)
        precondition(confirmation?.app.installedExternalVersionID == "101" && confirmation?.cleanup == nil)
    }
}
