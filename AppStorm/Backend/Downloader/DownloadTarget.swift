import Foundation

/// A download belongs to one storefront, account and platform. Device
/// tracking still identifies the installed app by bundle ID alone.
struct DownloadTarget: Codable, Hashable {
    var accountID: String
    var region: String
    var bundleID: String
    var appID: Int64
    var platform: String
    var version: String
    var externalVersionID: String?

    /// Old records may lack metadata. A known mismatch must never be
    /// disguised as the requested build by the catalog fields.
    func resolved(with data: Data) -> DownloadTarget? {
        guard !data.isEmpty,
              let metadata = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return self }
        if let bundle = metadata["softwareVersionBundleId"] as? String, bundle != bundleID { return nil }
        if let item = metadata["itemId"], StoreProtocol.string(item) != String(appID) { return nil }
        if let number = metadata["softwareVersionExternalIdentifier"] as? NSNumber,
           CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        var result = self
        let identifier = StoreProtocol.string(metadata["softwareVersionExternalIdentifier"])
        if !identifier.isEmpty {
            if let externalVersionID, !externalVersionID.isEmpty, externalVersionID != identifier { return nil }
            result.externalVersionID = identifier
        }
        if let display = metadata["bundleShortVersionString"] as? String, !display.isEmpty {
            result.version = display
        }
        return result
    }

    private func sameScope(as other: DownloadTarget) -> Bool {
        accountID == other.accountID && region == other.region && bundleID == other.bundleID
            && appID == other.appID && platform == other.platform
    }

    /// Display versions are not sufficient evidence to delete a download.
    func isStrictUpgrade(from previous: DownloadTarget) -> Bool {
        guard !accountID.isEmpty, !region.isEmpty, !bundleID.isEmpty, !platform.isEmpty, appID > 0,
              sameScope(as: previous), let current = buildNumber, let old = previous.buildNumber
        else { return false }
        return current > old && version.compare(previous.version, options: [.numeric]) != .orderedAscending
    }

    private var buildNumber: Int64? {
        guard let externalVersionID, externalVersionID.utf8.allSatisfy({ (48 ... 57).contains($0) }),
              let value = Int64(externalVersionID), value > 0 else { return nil }
        return value
    }

    /// Coalescing is symmetric. A request for the latest version must
    /// never share the resolution of an explicitly selected older build.
    func isSameRequest(as other: DownloadTarget) -> Bool {
        matches(other) && other.matches(self)
    }

    private func matches(_ held: DownloadTarget) -> Bool {
        guard sameScope(as: held) else { return false }
        if let externalVersionID, !externalVersionID.isEmpty {
            return externalVersionID == held.externalVersionID
        }
        return version == held.version
    }

    /// Read current attributes, since URL resource values may still describe
    /// a previous attempt. A completed record can outlive the actual file.
    static func isUsableFile(_ file: URL) -> Bool {
        let path = file.path
        guard let info = try? FileManager.default.attributesOfItem(atPath: path),
              info[.type] as? FileAttributeType == .typeRegular,
              let size = info[.size] as? NSNumber, size.int64Value > 0
        else { return false }
        return FileManager.default.isReadableFile(atPath: path)
    }

    func preferred<Record>(in candidates: some Sequence<DownloadCandidate<Record>>) -> Record? {
        var running: Record?
        var resumable: Record?
        for candidate in candidates where matches(candidate.target) {
            switch candidate.status {
            case .completed:
                guard Self.isUsableFile(candidate.file) else { continue }
                return candidate.record
            case .pending, .downloading, .finalizing:
                if running == nil { running = candidate.record }
            case .paused, .failed:
                if resumable == nil { resumable = candidate.record }
            }
        }
        return running ?? resumable
    }
}

struct DownloadCandidate<Record> {
    let record: Record
    let target: DownloadTarget
    let status: PackageState.Status
    let file: URL
}
