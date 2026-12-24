import Foundation

@main
struct DownloadTargetChecks {
    static func main() throws {
        let wanted = DownloadTarget(
            accountID: "a", region: "US", bundleID: "example.notes", appID: 42,
            platform: "iPhone", version: "1.0", externalVersionID: "101"
        )
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        func candidate(_ target: DownloadTarget, _ status: PackageState.Status = .pending) -> DownloadCandidate<String> {
            DownloadCandidate(record: status.rawValue, target: target, status: status, file: file)
        }

        var other = wanted
        other.accountID = "b"
        precondition(wanted.preferred(in: [candidate(other)]) == nil)
        precondition(wanted.preferred(in: [candidate(wanted)]) == "pending")

        for key in [\DownloadTarget.region, \.bundleID, \.platform] {
            var mismatch = wanted
            mismatch[keyPath: key] = "other"
            precondition(wanted.preferred(in: [candidate(mismatch)]) == nil)
        }
        for platform in ["iPad", "AppleTV"] {
            var otherPlatform = wanted
            otherPlatform.platform = platform
            precondition(wanted.preferred(in: [candidate(otherPlatform)]) == nil)
            precondition(otherPlatform.preferred(in: [candidate(otherPlatform)]) == "pending")
        }
        var differentApp = wanted
        differentApp.appID = 43
        precondition(wanted.preferred(in: [candidate(differentApp)]) == nil)
        var old = wanted
        old.externalVersionID = "100"
        precondition(wanted.preferred(in: [candidate(old)]) == nil)
        precondition(wanted.isStrictUpgrade(from: old))
        var conflictingVersion = old
        conflictingVersion.version = "2.0"
        precondition(!wanted.isStrictUpgrade(from: conflictingVersion))
        precondition(!old.isStrictUpgrade(from: wanted))
        precondition(!wanted.isStrictUpgrade(from: wanted))
        for key in [\DownloadTarget.accountID, \.region, \.bundleID, \.platform] {
            var mismatch = old
            mismatch[keyPath: key] = "other"
            precondition(!wanted.isStrictUpgrade(from: mismatch))
            var unknown = wanted
            unknown[keyPath: key] = ""
            mismatch[keyPath: key] = ""
            precondition(!unknown.isStrictUpgrade(from: mismatch))
        }
        precondition(!differentApp.isStrictUpgrade(from: old))
        for invalid in [nil, "", "0", "-1", "+1", "v1"] {
            var unknown = old
            unknown.externalVersionID = invalid
            unknown.version = "0.5"
            precondition(!wanted.isStrictUpgrade(from: unknown))
            precondition(!unknown.isStrictUpgrade(from: wanted))
        }
        old.externalVersionID = nil
        precondition(wanted.preferred(in: [candidate(old)]) == nil)
        var renamed = wanted
        renamed.version = "1"
        precondition(wanted.preferred(in: [candidate(renamed)]) == "pending")

        let metadata = try PropertyListSerialization.data(fromPropertyList: [
            "softwareVersionExternalIdentifier": 101, "bundleShortVersionString": "2.0",
        ], format: .binary, options: 0)
        guard let resolved = old.resolved(with: metadata) else { fatalError("Missing download") }
        precondition(old.preferred(in: [candidate(resolved)]) == nil)
        precondition(wanted.preferred(in: [candidate(resolved)]) == "pending")
        precondition(old.resolved(with: Data()) == old)
        var wrongPin = wanted
        wrongPin.externalVersionID = "102"
        precondition(wrongPin.resolved(with: metadata) == nil)

        for bad in [
            ["softwareVersionExternalIdentifier": true] as [String: Any],
            ["softwareVersionBundleId": "different.app"],
            ["itemId": 43],
        ] {
            let conflicting = try PropertyListSerialization.data(fromPropertyList: bad, format: .binary, options: 0)
            precondition(old.resolved(with: conflicting) == nil)
        }

        var processing = PackageState(status: .finalizing)
        precondition(wanted.preferred(in: [candidate(wanted, .paused), candidate(wanted, processing.status)]) == "finalizing")
        processing.start()
        precondition(processing.status == .finalizing)
        processing.resetIfNotCompleted()
        precondition(processing.status == .paused)

        let options = [candidate(wanted, .failed), candidate(wanted, .downloading), candidate(wanted, .completed)]
        precondition(wanted.preferred(in: options) == "downloading")
        precondition(wanted.preferred(in: [candidate(wanted, .completed)]) == nil)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        precondition(wanted.preferred(in: options) == "downloading", "A zero-byte file is not an IPA")
        try Data([1]).write(to: file)
        precondition(wanted.preferred(in: options) == "completed")
        precondition(wanted.preferred(in: [candidate(wanted, .paused)]) == "paused")
        precondition(wanted.preferred(in: [candidate(wanted, .failed)]) == "failed")
        print("Download target selection checks passed.")
    }
}
