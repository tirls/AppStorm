//
//  PackageManifest.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/13.
//

import ApplePackage
import Foundation

private let packagesDir = {
    let ret = documentsDirectory.appendingPathComponent("Packages")
    try? FileManager.default.createDirectory(at: ret, withIntermediateDirectories: true)
    return ret
}()

@Observable
class PackageManifest: Identifiable, Codable, Hashable, Equatable {
    @ObservationIgnored private(set) var id: UUID = .init()

    @ObservationIgnored private(set) var account: AppStore.UserAccount
    @ObservationIgnored private(set) var package: AppStore.AppPackage

    @ObservationIgnored private(set) var url: URL
    @ObservationIgnored private(set) var signatures: [ApplePackage.Sinf]
    @ObservationIgnored private(set) var iTunesMetadata: Data

    @ObservationIgnored private(set) var creation: Date
    /// Older records carry no evidence of the user's choice. Only an
    /// explicit false can make a download eligible for automatic cleanup.
    @ObservationIgnored private var retainedForHistory: Bool?

    /// Derived when loading a record or renewing a download. A conflicting old record stays
    /// accessible by UUID, but cannot be reused for a new download.
    @ObservationIgnored private(set) var downloadTarget: DownloadTarget?

    enum DownloadResult {
        case completed, paused, failed, cancelled, removed
    }

    @ObservationIgnored private var waiters: [UUID: AsyncStream<DownloadResult>.Continuation] = [:]
    @ObservationIgnored private var removed = false

    var state: PackageState = .init() {
        didSet {
            guard oldValue.status != state.status, let result = terminalResult else { return }
            notifyWaiters(result)
        }
    }

    var targetLocation: URL {
        packagesDir
            .appendingPathComponent(package.software.bundleID)
            .appendingPathComponent(package.software.version)
            .appendingPathComponent("\(id.uuidString)")
            .appendingPathExtension("ipa")
    }

    var completed: Bool {
        state.status == .completed
    }

    private var terminalResult: DownloadResult? {
        if removed { return .removed }
        return switch state.status {
        case .pending, .downloading, .finalizing: nil
        case .completed: .completed
        case .paused: .paused
        case .failed: .failed
        }
    }

    @MainActor
    func notifyRemoved() {
        removed = true
        notifyWaiters(.removed)
    }

    private func notifyWaiters(_ result: DownloadResult) {
        for waiter in waiters.values {
            waiter.yield(result)
            waiter.finish()
        }
        waiters.removeAll()
    }

    /// Check and subscribe in one main-actor turn with the download queue.
    @MainActor
    func waitForCompletion() async -> DownloadResult {
        if Task.isCancelled { return .cancelled }
        if let terminalResult { return terminalResult }
        let token = UUID()
        let (events, continuation) = AsyncStream<DownloadResult>.makeStream()
        waiters[token] = continuation
        defer { waiters[token] = nil }
        var iterator = events.makeAsyncIterator()
        guard let result = await iterator.next(), !Task.isCancelled else { return .cancelled }
        return result
    }

    @MainActor
    func installWhenReady(using install: @MainActor (URL) async throws -> Void) async throws {
        guard await waitForCompletion() == .completed, !removed, completed else { throw CancellationError() }
        let file = targetLocation
        guard DownloadTarget.isUsableFile(file) else { throw CocoaError(.fileReadNoSuchFile) }
        try Task.checkCancellation()
        try await install(file)
    }

    func retainForHistory() {
        retainedForHistory = true
    }

    /// Refresh the transfer details only after Apple has confirmed the
    /// originally selected version. Never substitute the catalog's latest.
    func replaceDownload(with output: ApplePackage.DownloadOutput) throws {
        guard let original = downloadTarget,
              let renewedURL = URL(string: output.downloadURL),
              let metadata = StoreProtocol.plist(output.iTunesMetadata),
              let renewed = original.resolved(with: output.iTunesMetadata)
        else { throw StoreDownloadError.invalidPackage }

        if let build = original.externalVersionID, !build.isEmpty {
            guard StoreProtocol.string(metadata["softwareVersionExternalIdentifier"]) == build
            else { throw StoreDownloadError.invalidPackage }
        } else {
            guard !original.version.isEmpty, metadata["bundleShortVersionString"] as? String == original.version
            else { throw StoreDownloadError.invalidPackage }
        }
        url = renewedURL
        signatures = output.sinfs
        iTunesMetadata = output.iTunesMetadata
        downloadTarget = renewed
    }

    func isEligibleForCleanup(after upgrade: DownloadTarget) -> Bool {
        guard completed, retainedForHistory == false, package.entityType != nil, let downloadTarget else { return false }
        return upgrade.isStrictUpgrade(from: downloadTarget)
    }

    init(
        account: AppStore.UserAccount, package: AppStore.AppPackage,
        downloadOutput: ApplePackage.DownloadOutput, fromHistory: Bool = false
    ) throws {
        retainedForHistory = fromHistory
        // Download records are plain files; keep the account's credentials in
        // the keychain only.
        self.account = account.removingCredentials()
        self.package = package
        guard let url = URL(string: downloadOutput.downloadURL) else {
            throw NSError(
                domain: "AppStorm.Download",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid download URL: \(downloadOutput.downloadURL)"],
            )
        }
        self.url = url
        signatures = downloadOutput.sinfs
        iTunesMetadata = downloadOutput.iTunesMetadata
        creation = .init()
        guard let target = DownloadTarget(package: package, account: account).resolved(with: iTunesMetadata) else {
            throw StoreDownloadError.invalidPackage
        }
        downloadTarget = target
    }

    required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        // Records written by earlier versions carry the full account.
        account = try container.decode(AppStore.UserAccount.self, forKey: .account).removingCredentials()
        package = try container.decode(AppStore.AppPackage.self, forKey: .package)
        url = try container.decode(URL.self, forKey: .url)
        signatures = try container.decode([ApplePackage.Sinf].self, forKey: .signatures)
        iTunesMetadata = try container.decodeIfPresent(Data.self, forKey: .iTunesMetadata) ?? Data()
        creation = try container.decode(Date.self, forKey: .creation)
        retainedForHistory = try? container.decode(Bool.self, forKey: .retainedForHistory)
        state = try container.decode(PackageState.self, forKey: .runtime)
        downloadTarget = DownloadTarget(package: package, account: account).resolved(with: iTunesMetadata)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(account, forKey: .account)
        try container.encode(package, forKey: .package)
        try container.encode(url, forKey: .url)
        try container.encode(signatures, forKey: .signatures)
        try container.encode(iTunesMetadata, forKey: .iTunesMetadata)
        try container.encode(creation, forKey: .creation)
        try container.encodeIfPresent(retainedForHistory, forKey: .retainedForHistory)
        try container.encode(state, forKey: .runtime)
    }

    private enum CodingKeys: String, CodingKey {
        case id, account, package, url, signatures, iTunesMetadata, creation, runtime, retainedForHistory
    }

    /// Identity is the immutable UUID; hashing mutable fields like `state` would
    /// change a manifest's hash mid-download and break Set/Dictionary lookups.
    static func == (lhs: PackageManifest, rhs: PackageManifest) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

extension PackageManifest {
    func delete() throws {
        let file = targetLocation
        // Never recursively remove a directory that appeared in place of a
        // file. A concurrent download can also repopulate an empty parent.
        guard unlink(file.path) == 0 else {
            if errno == ENOENT { return }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var parent = file.deletingLastPathComponent()
        while parent.path.hasPrefix(packagesDir.path + "/"), rmdir(parent.path) == 0 {
            parent.deleteLastPathComponent()
        }
    }
}
