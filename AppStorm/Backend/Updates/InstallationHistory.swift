import Foundation

/// A delivery can coexist with a previous installation of the same bundle.
/// Both lists live in a single atomic snapshot so resolving a delivery cannot
/// lose the previous version or leave a second confirmation after a restart.
struct InstallationHistory<Software, Platform>
    where Software: Codable & Hashable & Identifiable, Software.ID == Int64,
          Platform: Codable & Hashable & RawRepresentable, Platform.RawValue == String
{
    struct Attempt: Codable, Identifiable {
        private(set) var id = UUID()
        let manifestID: UUID
        let software: Software
        let target: DownloadTarget

        init(manifestID: UUID, software: Software, target: DownloadTarget, sourcePlatform: Platform?) {
            self.manifestID = manifestID
            self.software = software
            // Search assumes iPhone for older archives. That default is
            // useful for future checks but cannot authorize a deletion.
            var target = target
            if sourcePlatform?.rawValue != target.platform { target.platform = "" }
            self.target = target
        }
    }

    struct App: Codable, Identifiable, Hashable {
        var id: String { bundleID }
        let bundleID: String
        let software: Software
        let entityType: Platform?
        let region: String
        let accountEmail: String
        let installedVersion: String
        let installedExternalVersionID: String?
        let installedAt: Date
        let manifestID: UUID?

        var latest: CatalogRelease?
        var checkedAt: Date?
        var failedAt: Date?
        var ignoredExternalVersionID: String?

        var isLegacy: Bool { manifestID == nil }

        var hasUpdate: Bool {
            guard let latest, !isIgnoringLatest else { return false }
            return VersionOrder.isNewer(
                version: latest.version, externalVersionID: latest.externalVersionID,
                than: installedVersion, otherExternalVersionID: installedExternalVersionID,
            )
        }

        var isIgnoringLatest: Bool {
            catalogEntry.ignores(ignoredExternalVersionID)
        }

        var catalogTarget: CatalogTarget {
            CatalogTarget(bundleID: bundleID, appID: software.id, region: region, platform: entityType?.rawValue ?? "iPhone")
        }

        var catalogEntry: CatalogEntry {
            CatalogEntry(target: catalogTarget, latest: latest, checkedAt: checkedAt, failedAt: failedAt)
        }

        mutating func apply(_ result: CatalogEntry) {
            latest = result.latest
            checkedAt = result.checkedAt
            failedAt = result.failedAt
        }
    }

    private struct Snapshot: Codable {
        var apps: [App] = []
        var pending: [Attempt] = []
    }

    private let file: URL
    private var snapshot = Snapshot()
    private var active: [String: UUID] = [:]

    var apps: [App] { snapshot.apps }
    var pending: [Attempt] { snapshot.pending }

    init(file: URL) throws {
        self.file = file
        do {
            let data = try Data(contentsOf: file)
            let decoder = JSONDecoder()
            if let legacy = try? decoder.decode([App].self, from: data) {
                snapshot.apps = legacy
            } else {
                snapshot = try decoder.decode(Snapshot.self, from: data)
            }
        } catch CocoaError.fileReadNoSuchFile {}
    }

    private mutating func save(_ next: Snapshot) throws {
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        snapshot = next
    }

    mutating func begin(_ attempt: Attempt) throws {
        let bundle = attempt.target.bundleID
        if let prior = pending.first(where: { $0.target.bundleID == bundle }) {
            try failed(prior)
        }
        active[bundle] = attempt.id
    }

    mutating func delivered(_ attempt: Attempt) throws {
        let bundle = attempt.target.bundleID
        guard active[bundle] == attempt.id else { return }
        var next = snapshot
        next.pending.append(attempt)
        try save(next)
        active[bundle] = nil
    }

    struct Confirmation {
        let app: App
        let cleanup: Attempt?
    }

    mutating func confirm(_ attempt: Attempt, cleanupEnabled: Bool = false) throws -> Confirmation? {
        guard let current = pending.first(where: { $0.id == attempt.id }) else { return nil }
        let previous = apps.first { $0.bundleID == current.target.bundleID }
        let app = try markInstalled(current)
        // Only authorize a deletion after both the confirmation and the
        // removal of this pending attempt have reached disk.
        guard cleanupEnabled, let previous, !previous.isLegacy,
              let platform = previous.entityType?.rawValue,
              current.target.isStrictUpgrade(from: DownloadTarget(
                  accountID: previous.accountEmail, region: previous.region, bundleID: previous.bundleID,
                  appID: previous.software.id, platform: platform, version: previous.installedVersion,
                  externalVersionID: previous.installedExternalVersionID
              ))
        else { return Confirmation(app: app, cleanup: nil) }
        return Confirmation(app: app, cleanup: current)
    }

    mutating func markInstalled(_ current: Attempt) throws -> App {
        let target = current.target
        var entry = App(
            bundleID: target.bundleID, software: current.software,
            entityType: Platform(rawValue: target.platform), region: target.region,
            accountEmail: target.accountID, installedVersion: target.version,
            installedExternalVersionID: target.externalVersionID, installedAt: Date(),
            manifestID: current.manifestID
        )
        if let existing = apps.first(where: { $0.bundleID == target.bundleID }),
           let cached = existing.catalogEntry.cached(for: entry.catalogTarget) {
            entry.apply(cached)
            entry.ignoredExternalVersionID = existing.ignoredExternalVersionID
        }
        var next = snapshot
        next.pending.removeAll { $0.target.bundleID == target.bundleID }
        next.apps.removeAll { $0.bundleID == target.bundleID }
        next.apps.append(entry)
        try save(next)
        active[target.bundleID] = nil
        return entry
    }

    mutating func failed(_ attempt: Attempt) throws {
        guard pending.contains(where: { $0.id == attempt.id }) else { return }
        var next = snapshot
        next.pending.removeAll { $0.id == attempt.id }
        try save(next)
    }

    mutating func stopTracking(bundleID: String) throws {
        var next = snapshot
        next.apps.removeAll { $0.bundleID == bundleID }
        next.pending.removeAll { $0.target.bundleID == bundleID }
        try save(next)
        active[bundleID] = nil
    }

    mutating func updateCatalog(_ updates: [App]) throws {
        var next = snapshot
        for update in updates {
            guard let index = next.apps.firstIndex(where: {
                $0.catalogTarget == update.catalogTarget && $0.installedAt == update.installedAt
            }) else { continue }
            next.apps[index].apply(update.catalogEntry)
            next.apps[index].ignoredExternalVersionID = update.ignoredExternalVersionID
        }
        try save(next)
    }
}

enum VersionOrder {
    /// Compares two releases of the same app: by Apple's version identifiers
    /// when both are known, otherwise by their version strings.
    static func isNewer(
        version: String, externalVersionID: String?,
        than otherVersion: String, otherExternalVersionID: String?,
    ) -> Bool {
        if let lhs = externalVersionID.flatMap(Int64.init), let rhs = otherExternalVersionID.flatMap(Int64.init) {
            return lhs > rhs
        }
        return version.compare(otherVersion, options: [.numeric]) == .orderedDescending
    }
}
