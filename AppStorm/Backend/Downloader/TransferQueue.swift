import Foundation

/// Each invocation owns its staging file. After cancellation the transport
/// still sends a terminal event when its underlying resources are released.
@MainActor
protocol PackageTransport {
    func start(
        _ url: URL, staging: URL,
        event: @escaping @MainActor @Sendable (TransferEvent) -> Void
    ) -> TransferControl
}

enum TransferEvent: Sendable {
    case progress(Double)
    case speed(Int64)
    case finished(Result<Void, Error>)
}

struct TransferControl {
    let pause: @MainActor () -> Void
    let resume: @MainActor () -> Void
    let cancel: @MainActor () -> Void
}

@MainActor
final class TransferQueue {
    enum Update {
        case started
        case progress(Double)
        case speed(Int64)
        case finalizing
        case completed
        case failed(Error)
    }

    private final class Job {
        enum Phase { case waiting, running, paused, finalizing }
        var phase = Phase.waiting
        let id: UUID
        let url: URL
        let destination: URL
        // Digger stores its output by basename in a shared directory.
        let cacheName: String
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("ipa")
        let prepare: @Sendable (URL) async throws -> Void
        let notify: @MainActor (Update) -> Void
        var control: TransferControl?

        init(
            id: UUID, url: URL, destination: URL,
            prepare: @escaping @Sendable (URL) async throws -> Void,
            notify: @escaping @MainActor (Update) -> Void
        ) {
            self.id = id
            self.url = url
            cacheName = url.lastPathComponent.folding(
                options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")
            )
            self.destination = destination
            self.prepare = prepare
            self.notify = notify
        }
    }

    private let transport: PackageTransport
    private var jobs: [UUID: Job] = [:]
    private var waiting: [Job] = []
    private var owners: [String: Job] = [:]

    init(transport: PackageTransport) {
        self.transport = transport
    }

    func submit(
        id: UUID, url: URL, destination: URL,
        prepare: @escaping @Sendable (URL) async throws -> Void,
        notify: @escaping @MainActor (Update) -> Void
    ) {
        let job = Job(id: id, url: url, destination: destination, prepare: prepare, notify: notify)
        guard jobs[id] == nil else { return }
        jobs[id] = job
        waiting.append(job)
        schedule()
    }

    private func schedule() {
        // Paused tasks normally keep their partial bytes. A paused owner
        // cannot monopolize another account's same-named download.
        for job in waiting {
            if let owner = owners[job.cacheName], owner.phase == .paused, jobs[owner.id] === owner {
                cancel(id: owner.id)
            }
        }

        while owners.values.count(where: { $0.phase == .running }) < 3,
              let index = waiting.firstIndex(where: { owners[$0.cacheName] == nil || owners[$0.cacheName] === $0 }) {
            let job = waiting.remove(at: index)
            owners[job.cacheName] = job
            job.phase = .running
            job.notify(.started)
            if let control = job.control {
                control.resume()
            } else {
                job.control = transport.start(job.url, staging: job.staging) { [weak self, weak job] event in
                    guard let self, let job else { return }
                    self.receive(event, job: job)
                }
            }
        }
    }

    func pause(id: UUID) {
        guard let job = jobs[id], job.phase == .running || job.phase == .waiting else { return }
        waiting.removeAll { $0 === job }
        if job.phase == .running { job.control?.pause() }
        job.phase = .paused
        schedule()
    }

    @discardableResult
    func resume(id: UUID) -> Bool {
        guard let job = jobs[id], job.phase == .paused else { return false }
        job.phase = .waiting
        waiting.append(job)
        schedule()
        return true
    }

    func cancelAll() {
        waiting.removeAll()
        let removed = jobs
        jobs.removeAll()
        for job in removed.values { job.control?.cancel() }
    }

    func cancel(id: UUID) {
        guard let job = jobs.removeValue(forKey: id) else { return }
        waiting.removeAll { $0 === job }
        // Keep the filename reserved until the transport acknowledges cancellation.
        job.control?.cancel()
    }

    private func receive(_ event: TransferEvent, job: Job) {
        guard owners[job.cacheName] === job else { return }
        if case .finished = event {
            owners[job.cacheName] = nil
            job.control = nil
            if jobs[job.id] === job {
                // A terminal response can race a just-issued pause. Never
                // publish it into a different transfer or leave it queued.
                if job.phase == .paused {
                    jobs[job.id] = nil
                } else if job.phase == .waiting {
                    waiting.removeAll { $0 === job }
                    job.phase = .running
                }
            }
            schedule()
        }
        guard jobs[job.id] === job, job.phase == .running else {
            if case .finished = event { discard(job.staging) }
            return
        }
        switch event {
        case let .progress(fraction): job.notify(.progress(fraction))
        case let .speed(bytes): job.notify(.speed(bytes))
        case let .finished(result):
            switch result {
            case let .failure(error):
                discard(job.staging)
                jobs[job.id] = nil
                job.notify(.failed(error))
            case .success:
                job.phase = .finalizing
                job.notify(.finalizing)
                finalize(job)
            }
        }
    }

    private func discard(_ url: URL) {
        Task.detached { try? FileManager.default.removeItem(at: url) }
    }

    private func finalize(_ job: Job) {
        let staging = job.staging
        let destination = job.destination
        let prepare = job.prepare
        Task {
            do {
                try await Task.detached {
                    try await prepare(staging)
                    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                }.value
                // One atomic, non-overwriting rename, serialized with deletion.
                // No validation, copying or signing runs on the main actor.
                guard jobs[job.id] === job else {
                    discard(staging)
                    return
                }
                guard renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                jobs[job.id] = nil
                job.notify(.completed)
            } catch {
                discard(staging)
                guard jobs[job.id] === job else { return }
                jobs[job.id] = nil
                job.notify(.failed(error))
            }
        }
    }
}
