//
//  AppleComponents.swift
//  AppStorm
//
//  The Apple components (several hundred MB transferred, about 78 MB on disk) that
//  ipatool's Store engine downloads on first use. Views that show their state
//  call beginObserving()/endObserving(); the status is polled once a second
//  only while at least one of them is visible or a download runs.
//

import Foundation
import Observation

@MainActor
@Observable
final class AppleComponents {
    static let shared = AppleComponents()

    private(set) var status: IPATool.AssetsStatus?
    private(set) var isPreparing = false
    private(set) var lastError: String?
    /// Smoothed transfer rate in bytes per second while downloading.
    private(set) var bytesPerSecond: Double = 0

    private var observers = 0
    private var pollTask: Task<Void, Never>?
    private var lastSample: (bytes: Int64, time: Date)?

    var isDownloading: Bool {
        isPreparing || status?.downloading == true
    }

    func beginObserving() {
        observers += 1
        refresh()
        startPolling()
    }

    func endObserving() {
        observers = max(0, observers - 1)
        stopPollingIfIdle()
    }

    func refresh() {
        guard let next = IPATool.assetsStatus() else { return }
        let now = Date()
        if next.downloading, let last = lastSample, next.fetched >= last.bytes {
            let elapsed = now.timeIntervalSince(last.time)
            if elapsed > 0 {
                let rate = Double(next.fetched - last.bytes) / elapsed
                bytesPerSecond = bytesPerSecond == 0 ? rate : bytesPerSecond * 0.7 + rate * 0.3
            }
        } else if !next.downloading {
            bytesPerSecond = 0
        }
        lastSample = (next.fetched, now)
        if next != status {
            status = next
        }
    }

    /// Downloads the components now, for example on Wi-Fi before signing in.
    func prepare() async {
        guard !isPreparing else { return }
        isPreparing = true
        lastError = nil
        startPolling()
        do {
            try await IPATool.prepareAssets()
            logger.info("Apple components prepared")
        } catch {
            logger.error("Apple components failed: \(error.localizedDescription)")
            lastError = error.localizedDescription
        }
        isPreparing = false
        refresh()
        stopPollingIfIdle()
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.refresh()
            }
        }
    }

    private func stopPollingIfIdle() {
        guard observers == 0, !isPreparing else { return }
        pollTask?.cancel()
        pollTask = nil
    }
}
