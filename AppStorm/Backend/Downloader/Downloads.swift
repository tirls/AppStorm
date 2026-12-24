//
//  Downloads.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import Foundation
import Logging

@Observable
@MainActor
class Downloads {
    static let this = Downloads()
    let resolutions = DownloadResolutions<ApplePackage.DownloadOutput, PackageManifest>()

    @ObservationIgnored
    private var _manifests = Persist<[PackageManifest]>(key: "DownloadRequests", defaultValue: [])

    @ObservationIgnored
    private var lastProgressUpdates: [UUID: CFAbsoluteTime] = [:]

    @ObservationIgnored private let transfers = TransferQueue(transport: DiggerTransport())
    @ObservationIgnored private let uses = PackageFileUses()
    @ObservationIgnored private var retries: [UUID: Task<Void, Never>] = [:]
    var deletionFailed = false

    private static let speedFormatter: ByteCountFormatter = {
        let fmt = ByteCountFormatter()
        fmt.allowedUnits = .useAll
        fmt.countStyle = .file
        return fmt
    }()

    var manifests: [PackageManifest] {
        get {
            access(keyPath: \.manifests)
            return _manifests.wrappedValue
        }
        set {
            withMutation(keyPath: \.manifests) {
                _manifests.wrappedValue = newValue
            }
        }
    }

    /// Stored, not computed: a computed property would read each manifest's
    /// `state`, so every download progress tick would invalidate the badge,
    /// sidebar, and AppDelegate observers and re-render the whole TabView.
    /// Refresh it only when a status actually transitions.
    private(set) var runningTaskCount: Int = 0

    private func refreshRunningTaskCount() {
        runningTaskCount = manifests.count { $0.state.status == .downloading || $0.state.status == .finalizing }
    }

    private init() {
        for idx in manifests.indices {
            manifests[idx].state.resetIfNotCompleted()
        }
        // Rewrite the records once so credentials that earlier versions
        // stored in them are removed from disk.
        saveManifests()
        refreshRunningTaskCount()
    }

    func persistNow() throws {
        try _manifests.setAndSave(manifests)
    }

    func saveManifests() {
        _manifests.save()
    }

    func downloadRequest(for package: AppStore.AppPackage, account: AppStore.UserAccount) -> PackageManifest? {
        let wanted = DownloadTarget(package: package, account: account)
        guard !wanted.region.isEmpty else { return nil }
        let candidates = manifests.lazy.compactMap { manifest -> DownloadCandidate<PackageManifest>? in
            guard let target = manifest.downloadTarget, target.bundleID == wanted.bundleID else { return nil }
            return DownloadCandidate(
                record: manifest, target: target, status: manifest.state.status, file: manifest.targetLocation
            )
        }
        return wanted.preferred(in: candidates)
    }

    func add(request: PackageManifest) throws {
        // A history selection must survive a restart even if transfer
        // callbacks have not arrived yet.
        try withMutation(keyPath: \.manifests) {
            try _manifests.setAndSave(manifests + [request])
        }
    }

    func suspend(request: PackageManifest) {
        guard [.pending, .downloading].contains(request.state.status) else { return }
        retries.removeValue(forKey: request.id)?.cancel()
        transfers.pause(id: request.id)
        request.state.resetIfNotCompleted()
        statusChanged()
    }

    func resume(request: PackageManifest) {
        guard isTracked(request), retries[request.id] == nil,
              [.pending, .paused].contains(request.state.status) else { return }
        request.state.start()
        if !transfers.resume(id: request.id) {
            submit(request)
        }
        statusChanged()
    }

    private func submit(_ request: PackageManifest) {
        let package = request.package
        let signatures = request.signatures
        let metadata = request.iTunesMetadata
        request.state = PackageState()
        transfers.submit(id: request.id, url: request.url, destination: request.targetLocation) { file in
            try StorePackageValidator.validate(at: file, package: package)
            try await SignatureInjector.inject(sinfs: signatures, iTunesMetadata: metadata, into: file.path)
        } notify: { [weak self, weak request] update in
            guard let self, let request else { return }
            self.receive(update, for: request)
        }
    }

    private func receive(_ update: TransferQueue.Update, for request: PackageManifest) {
        switch update {
        case .started:
            request.state.status = .downloading
        case let .progress(fraction):
            guard fraction.isFinite else { return }
            let now = CFAbsoluteTimeGetCurrent()
            guard fraction >= 1 || now - (lastProgressUpdates[request.id] ?? 0) >= 0.2 else { return }
            lastProgressUpdates[request.id] = now
            request.state.percent = min(1, max(0, fraction))
            return
        case let .speed(bytes):
            request.state.speed = Self.speedFormatter.string(fromByteCount: bytes)
            return
        case .finalizing:
            request.state.status = .finalizing
        case .completed:
            request.state.complete()
        case let .failed(error):
            request.state.error = error.localizedDescription
        }
        lastProgressUpdates[request.id] = nil
        statusChanged()
    }

    private func statusChanged() {
        refreshRunningTaskCount()
        saveManifests()
    }

    func restart(request: PackageManifest) {
        guard isTracked(request), request.state.status == .failed, retries[request.id] == nil else { return }
        let store = AppStore.this
        guard let target = request.downloadTarget else {
            request.state.error = StoreDownloadError.invalidPackage.localizedDescription
            saveManifests()
            return
        }
        guard let account = store.eligibleAccounts(for: target.region).first(where: { $0.id == target.accountID }),
              let login = store.login(for: account.id), !store.needsSignIn(account) else {
            request.state.error = StoreIssue.expiredSession.message(price: nil)
            saveManifests()
            return
        }

        // A failed transfer may have an expired URL. Resolve the original
        // build again and validate the response before replacing its details.
        let package = request.downloadedPackage
        request.state = PackageState()
        statusChanged()
        retries[request.id] = Task {
            defer { if !Task.isCancelled { retries[request.id] = nil } }
            do {
                let output = try await resolveDownload(package, login: login)
                try Task.checkCancellation()
                guard isTracked(request), store.isCurrent(login), !store.needsSignIn(account) else {
                    throw CancellationError()
                }
                try request.replaceDownload(with: output)
                submit(request)
            } catch {
                guard !Task.isCancelled, isTracked(request) else { return }
                let issue = store.isCurrent(login) ? StoreIssue(error) : .expiredSession
                request.state.error = issue.message(price: package.software.price)
            }
            statusChanged()
        }
    }

    func beginUse(_ manifest: PackageManifest) -> UUID { uses.begin(manifest) }
    func endUse(_ token: UUID) { uses.end(token) }

    func removeOlderDownloads(after upgrade: DownloadTarget, keeping id: UUID) {
        var removed = Set<UUID>()
        for record in manifests {
            do {
                if try uses.removeIfEligible(
                    record, after: upgrade, keeping: id, pending: UpdateTracker.this.isPendingInstallation(record.id)
                ) {
                    record.notifyRemoved()
                    removed.insert(record.id)
                }
            } catch {
                deletionFailed = true
            }
        }
        forget(removed)
    }

    func delete(request: PackageManifest) {
        guard isTracked(request) else { return }
        transfers.cancel(id: request.id)
        remove([request])
    }

    func removeAll() {
        resolutions.removeAll()
        transfers.cancelAll()
        remove(manifests)
    }

    private func remove(_ records: [PackageManifest]) {
        var removed = Set<UUID>()
        for record in records {
            retries.removeValue(forKey: record.id)?.cancel()
            lastProgressUpdates[record.id] = nil
            do {
                try record.delete()
                record.notifyRemoved()
                removed.insert(record.id)
            } catch {
                // The file still belongs to this record. Keep it visible so
                // users can retry deletion and waiters are never stranded.
                if !record.completed { record.state.error = error.localizedDescription }
                deletionFailed = true
            }
        }
        forget(removed)
        statusChanged()
    }

    private func forget(_ removed: Set<UUID>) {
        guard !removed.isEmpty else { return }
        manifests.removeAll { removed.contains($0.id) }
        do {
            try persistNow()
        } catch {
            deletionFailed = true
        }
    }

    private func isTracked(_ request: PackageManifest) -> Bool {
        manifests.contains { $0 === request }
    }
}
