@preconcurrency import Digger
import Foundation

struct DiggerTransport: PackageTransport {
    func start(
        _ url: URL, staging: URL,
        event: @escaping @MainActor @Sendable (TransferEvent) -> Void
    ) -> TransferControl {
        let attempt = DiggerAttempt(source: url, staging: staging, event: event)
        attempt.start()
        return TransferControl(pause: attempt.pause, resume: attempt.resume, cancel: attempt.cancel)
    }
}

/// Digger keys live tasks and partial files by URL. Its completed files use
/// just the filename, which TransferQueue reserves through the terminal event.
/// All mutable attempt state and disk operations are confined to the worker.
private final class DiggerAttempt: @unchecked Sendable {
    private static let worker = DispatchQueue(label: "io.github.tirls.AppStorm.Digger", qos: .utility)
    private static let manager: DiggerManager = {
        let manager = DiggerManager.shared
        manager.maxConcurrentTasksCount = 3
        manager.startDownloadImmediately = false
        manager.logLevel = .none
        DiggerCache.cachesDirectory = "io.github.tirls.AppStorm.Transfers"
        return manager
    }()

    private let source: URL
    private let staging: URL
    private let event: @MainActor @Sendable (TransferEvent) -> Void
    private var active: URL?
    private var received: Int64 = 0

    init(source: URL, staging: URL, event: @escaping @MainActor @Sendable (TransferEvent) -> Void) {
        self.source = source
        self.staging = staging
        self.event = event
    }

    func start() {
        Self.worker.async { [self] in
            do {
                let manager = Self.manager
                // HTTP never transmits a fragment. Keep signed paths and query bytes intact.
                let base = source.absoluteString.prefix { $0 != "#" }
                guard let url = URL(string: base + "#" + UUID().uuidString) else { throw URLError(.badURL) }
                let folder = DiggerCache.cachesDirectory.cacheDir
                let name = url.lastPathComponent
                let files = FileManager.default
                guard !["", ".", ".."].contains(name), !name.contains("/"), !name.contains("\0"),
                      try files.attributesOfItem(atPath: folder)[.type] as? FileAttributeType == .typeDirectory
                else { throw URLError(.badURL) }

                let cache = URL(fileURLWithPath: folder + "/" + name)
                if files.fileExists(atPath: cache.path) {
                    guard try files.attributesOfItem(atPath: cache.path)[.type] as? FileAttributeType == .typeRegular
                    else { throw URLError(.cannotCreateFile) }
                    try files.removeItem(at: cache)
                }
                active = url
                manager.download(with: url)
                    .progress { [self] progress in
                        let value = progress.fractionCompleted
                        let count = progress.completedUnitCount
                        Self.worker.async { [self] in
                            guard active != nil else { return }
                            received = max(count, received)
                            send(.progress(value))
                        }
                    }
                    .speed { [self] speed in
                        Self.worker.async { [self] in
                            if active != nil { send(.speed(speed)) }
                        }
                    }
                    .completion { [self] result in
                        Self.worker.async { [self] in
                            finish(result, cache: cache)
                        }
                    }
                manager.startTask(for: url)
            } catch {
                send(.finished(.failure(error)))
            }
        }
    }

    private func finish(_ result: Digger.Result<URL>, cache: URL) {
        guard let url = active else { return }
        active = nil
        let partial = url.absoluteString.sha1().tmpDir
        do {
            switch result {
            case let .success(file):
                // Digger also reports success for a cache hit (followed by a
                // second callback), and when moving the temporary file failed.
                // Only bytes observed on this seed can be staged.
                let files = FileManager.default
                guard file.path == cache.path, received > 0,
                      !files.fileExists(atPath: partial) else {
                    throw URLError(.cannotOpenFile)
                }
                let info = try files.attributesOfItem(atPath: file.path)
                guard info[.type] as? FileAttributeType == .typeRegular,
                      (info[.size] as? NSNumber)?.int64Value == received else {
                    throw URLError(.cannotDecodeContentData)
                }
                try files.moveItem(at: file, to: staging)
                send(.finished(.success(())))
            case let .failure(error):
                throw error
            }
        } catch {
            // UUID fragments isolate attempts, so failed partials cannot be resumed.
            try? FileManager.default.removeItem(atPath: partial)
            send(.finished(.failure(error)))
        }
    }

    private func send(_ update: TransferEvent) {
        DispatchQueue.main.async { [event] in event(update) }
    }

    func pause() {
        Self.worker.async { [self] in
            if let active { Self.manager.stopTask(for: active) }
        }
    }

    func resume() {
        Self.worker.async { [self] in
            if let active { Self.manager.startTask(for: active) }
        }
    }

    func cancel() {
        Self.worker.async { [self] in
            if let active { Self.manager.cancelTask(for: active) }
        }
    }
}
