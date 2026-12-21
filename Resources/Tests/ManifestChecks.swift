import ApplePackage
import Foundation

enum AppStore {}
let documentsDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
struct IPAToolAccount: Codable, Hashable, Sendable {
    var email: String
    var password: String?
}

@main
struct ManifestChecks {
    static func main() async throws {
        defer { try? FileManager.default.removeItem(at: documentsDirectory) }
        let account = AppStore.UserAccount(account: ApplePackage.Account(
            email: "a@example.test", password: "old-password", appleId: "a@example.test", store: "143441",
            firstName: "", lastName: "", passwordToken: "old-token", directoryServicesIdentifier: "", cookie: []
        ))
        let software = ApplePackage.Software(
            id: 42, bundleID: "com.example.notes", name: "Notes", version: "3.0", artistName: "test",
            sellerName: "test", description: "", averageUserRating: 0, userRatingCount: 0, artworkUrl: "",
            screenshotUrls: [], minimumOsVersion: "", releaseDate: "", primaryGenreName: ""
        )
        var package = AppStore.AppPackage(software: software, entityType: .iPhone)
        package.externalVersionID = "101"
        let metadata = try PropertyListSerialization.data(fromPropertyList: [
            "softwareVersionExternalIdentifier": 101, "bundleShortVersionString": "2.0",
        ], format: .binary, options: 0)
        let output = ApplePackage.DownloadOutput(
            downloadURL: "https://example.test/notes.ipa", sinfs: [], bundleShortVersionString: "2.0",
            bundleVersion: "5", iTunesMetadata: metadata
        )
        var upgrade = DownloadTarget(package: package, account: account)
        upgrade.externalVersionID = "102"
        let ordinary = try PackageManifest(account: account, package: package, downloadOutput: output)
        let selected = try PackageManifest(account: account, package: package, downloadOutput: output, fromHistory: true)
        precondition(!ordinary.isEligibleForCleanup(after: upgrade))
        ordinary.state.complete()
        selected.state.complete()
        let data = try JSONEncoder().encode([ordinary, selected])
        let restored = try JSONDecoder().decode([PackageManifest].self, from: data)
        precondition(restored.filter { $0.isEligibleForCleanup(after: upgrade) } == [ordinary])
        precondition(restored[1].downloadedVersion == "2.0")
        precondition(restored[1].targetLocation == selected.targetLocation)
        precondition(restored[1].targetLocation.deletingLastPathComponent().lastPathComponent == "3.0")
        precondition(restored[1].account.account.passwordToken.isEmpty && !restored[1].account.containsPassword)

        let reused = try PackageManifest(account: account, package: package, downloadOutput: output)
        reused.state.status = .downloading
        reused.retainForHistory()
        reused.state.error = "Network unavailable"
        reused.state.start()
        reused.state.complete()
        let encoded = try JSONEncoder().encode(reused)
        let retry = try JSONDecoder().decode(PackageManifest.self, from: encoded)
        precondition(retry.id == reused.id && !retry.isEligibleForCleanup(after: upgrade))
        precondition(ordinary.isEligibleForCleanup(after: upgrade))

        let file = selected.targetLocation
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2]).write(to: file)
        let legacyData = try JSONEncoder().encode(selected)
        var fixture = try JSONSerialization.jsonObject(with: legacyData) as! [String: Any]
        for flag in [nil, "unknown"] {
            fixture["retainedForHistory"] = flag
            var archive = try JSONSerialization.data(withJSONObject: fixture)
            for _ in 0 ..< 2 {
                let legacy = try JSONDecoder().decode(PackageManifest.self, from: archive)
                precondition(legacy.id == selected.id && !legacy.isEligibleForCleanup(after: upgrade))
                let contents = try Data(contentsOf: legacy.targetLocation)
                precondition(contents == Data([1, 2]))
                archive = try JSONEncoder().encode(legacy)
            }
        }

        try selected.delete()
        precondition(!FileManager.default.fileExists(atPath: file.path))
        try selected.delete()
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        do {
            try selected.delete()
            fatalError("Unexpected directory removed as an IPA")
        } catch {
            precondition(FileManager.default.fileExists(atPath: file.path))
        }

        var replacement = output
        replacement.downloadURL = "https://example.test/renewed.ipa"
        replacement.sinfs = [Sinf(id: 42, sinf: Data([7]))]
        try retry.replaceDownload(with: replacement)
        let refreshed = try JSONDecoder().decode(PackageManifest.self, from: JSONEncoder().encode(retry))
        precondition(refreshed.url.absoluteString == replacement.downloadURL && refreshed.signatures == replacement.sinfs)
        precondition(refreshed.targetLocation == reused.targetLocation && refreshed.downloadedVersion == "2.0")
        precondition(!refreshed.isEligibleForCleanup(after: upgrade))
        for build in ["102", ""] {
            replacement.iTunesMetadata = try PropertyListSerialization.data(fromPropertyList: [
                "softwareVersionExternalIdentifier": build, "bundleShortVersionString": "2.0",
            ], format: .binary, options: 0)
            do {
                try retry.replaceDownload(with: replacement)
                fatalError("Retry lost its selected build")
            } catch StoreDownloadError.invalidPackage {
                precondition(retry.iTunesMetadata == metadata)
            }
        }
        var displayOnly = package
        displayOnly.externalVersionID = nil
        let unpinned = try PackageManifest(account: account, package: displayOnly, downloadOutput: replacement)
        replacement.bundleShortVersionString = "4.0"
        replacement.iTunesMetadata = try PropertyListSerialization.data(fromPropertyList: [
            "bundleShortVersionString": "4.0",
        ], format: .binary, options: 0)
        do {
            try unpinned.replaceDownload(with: replacement)
            fatalError("Retry followed a newer display version")
        } catch StoreDownloadError.invalidPackage {}

        let active = try PackageManifest(account: account, package: package, downloadOutput: output)
        active.state.status = .downloading
        let paused = Task { @MainActor in await active.waitForCompletion() }
        await Task.yield()
        active.state.resetIfNotCompleted()
        let stopped = await paused.value
        precondition(stopped == .paused)
        active.state.start()
        active.state.status = .finalizing
        let processing = Task { @MainActor in await active.waitForCompletion() }
        await Task.yield()
        active.state.error = "Cannot sign"
        let outcome = await processing.value
        precondition(outcome == .failed)
        let alreadyFailed = await active.waitForCompletion()
        precondition(alreadyFailed == .failed)

        active.state.start()
        let cancelled = Task { @MainActor in await active.waitForCompletion() }
        let survivor = Task { @MainActor in await active.waitForCompletion() }
        await Task.yield()
        cancelled.cancel()
        let cancelledResult = await cancelled.value
        precondition(cancelledResult == .cancelled)
        active.state.complete()
        let completed = await survivor.value
        precondition(completed == .completed)

        let removed = try PackageManifest(account: account, package: package, downloadOutput: output)
        let pending = Task { @MainActor in await removed.waitForCompletion() }
        await Task.yield()
        removed.notifyRemoved()
        let deleted = await pending.value
        precondition(deleted == .removed)
        removed.state.complete()
        let deletedBeforeWaiting = await removed.waitForCompletion()
        precondition(deletedBeforeWaiting == .removed)

        var installations = [URL]()
        for unready in [active, removed, selected] {
            do {
                try await unready.installWhenReady { installations.append($0) }
                fatalError("Missing file, removed download or directory used as IPA")
            } catch {
                precondition(installations.isEmpty)
            }
        }
        try Data().write(to: active.targetLocation)
        do {
            try await active.installWhenReady { installations.append($0) }
            fatalError("Empty file used as IPA")
        } catch {
            precondition(installations.isEmpty)
        }
        try Data([1, 2]).write(to: active.targetLocation)
        active.state.start()
        active.state.resetIfNotCompleted()
        do {
            try await active.installWhenReady { installations.append($0) }
            fatalError("Paused download installed")
        } catch {
            precondition(installations.isEmpty)
        }
        active.state.start()
        active.state.status = .finalizing
        let install = Task { @MainActor in
            try await active.installWhenReady { installations.append($0) }
        }
        await Task.yield()
        precondition(installations.isEmpty)
        active.state.complete()
        try await install.value
        precondition(installations == [active.targetLocation])

        var unknownPlatform = package
        unknownPlatform.entityType = nil
        let unspecified = try PackageManifest(account: account, package: unknownPlatform, downloadOutput: output)
        unspecified.state.complete()
        precondition(!unspecified.isEligibleForCleanup(after: upgrade))
        let usage = PackageFileUses()
        try Data([5]).write(to: ordinary.targetLocation)
        let first = usage.begin(ordinary)
        let second = usage.begin(ordinary)
        usage.end(first)
        let inUse = try usage.removeIfEligible(ordinary, after: upgrade, keeping: selected.id, pending: false)
        precondition(!inUse && DownloadTarget.isUsableFile(ordinary.targetLocation))
        usage.end(second)
        let awaiting = try usage.removeIfEligible(ordinary, after: upgrade, keeping: selected.id, pending: true)
        let keep = try usage.removeIfEligible(ordinary, after: upgrade, keeping: ordinary.id, pending: false)
        precondition(!awaiting && !keep && DownloadTarget.isUsableFile(ordinary.targetLocation))
        let cleaned = try usage.removeIfEligible(ordinary, after: upgrade, keeping: selected.id, pending: false)
        precondition(cleaned && !FileManager.default.fileExists(atPath: ordinary.targetLocation.path))
        print("Manifest checks passed.")
    }
}
