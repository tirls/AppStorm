import Foundation

struct CatalogTarget: Hashable {
    let bundleID: String
    let appID: Int64
    let region: String
    let platform: String
}

struct CatalogRelease: Codable, Hashable {
    var version: String
    var externalVersionID: String
    var releaseNotes: String?
    var releaseDate: String?
}

/// A successful omission clears the offer. A failed attempt never replaces
/// the previous successful result, including its timestamp.
struct CatalogEntry {
    let target: CatalogTarget
    var latest: CatalogRelease?
    var checkedAt: Date?
    var failedAt: Date?

    func needsCheck(at date: Date) -> Bool {
        guard failedAt == nil, let checkedAt else { return true }
        return date.timeIntervalSince(checkedAt) >= 60 * 60
    }

    func ignores(_ versionID: String?) -> Bool {
        guard let versionID else { return false }
        return latest?.externalVersionID == versionID
    }

    func cached(for current: CatalogTarget) -> CatalogEntry? {
        target == current ? self : nil
    }

    mutating func update(from results: [String: Any]?, at date: Date) {
        guard let results else {
            failedAt = date
            return
        }
        if let raw = results[String(target.appID)] {
            guard let item = raw as? [String: Any],
                  let offer = StoreDownloadProtocol.catalogVersion(in: item, requiringDisplay: true),
                  offer.bundleID == nil || offer.bundleID == target.bundleID,
                  let display = offer.display else {
                failedAt = date
                return
            }
            let notes = (item["whatsNew"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            latest = CatalogRelease(
                version: display, externalVersionID: offer.externalVersionID,
                releaseNotes: notes?.isEmpty == false ? notes : nil,
                releaseDate: item["latestVersionReleaseDate"] as? String
            )
        } else {
            latest = nil
        }
        checkedAt = date
        failedAt = nil
    }
}

@MainActor
final class UpdateCatalog {
    // One list entry per bundle. A newer check supersedes only the
    // overlapping entries, even when it targets a different storefront.
    private var requests: [String: UUID] = [:]
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func invalidate(bundleID: String) {
        requests[bundleID] = nil
    }

    struct Batch {
        let region: String
        let platform: String
        let appIDs: [Int64]
    }

    private struct Group: Hashable {
        let region: String
        let platform: String
    }

    func check(
        _ entries: [CatalogEntry],
        fetch: (Batch) async throws -> Data,
        receive: ([CatalogEntry]) -> Void
    ) async {
        let request = UUID()
        for entry in entries { requests[entry.target.bundleID] = request }
        defer {
            for entry in entries where requests[entry.target.bundleID] == request {
                requests[entry.target.bundleID] = nil
            }
        }
        let groups = Dictionary(grouping: entries) {
            Group(region: $0.target.region, platform: $0.target.platform)
        }
        for (group, members) in groups {
            let byID = Dictionary(grouping: members) { $0.target.appID }
            let ids = byID.keys.sorted()
            for start in stride(from: 0, to: ids.count, by: 50) {
                let batchIDs = Array(ids[start...].prefix(50))
                let batch = Batch(region: group.region, platform: group.platform, appIDs: batchIDs)
                guard !Task.isCancelled else { return }
                let data = try? await fetch(batch)
                guard !Task.isCancelled else { return }
                let current = batchIDs.flatMap { byID[$0] ?? [] }.filter { requests[$0.target.bundleID] == request }
                guard !current.isEmpty else { continue }
                let root = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let results = root?["results"] as? [String: Any]
                let date = now()
                receive(current.map { entry in
                    var entry = entry
                    entry.update(from: results, at: date)
                    return entry
                })
            }
        }
    }
}
