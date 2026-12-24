import Foundation
import Observation
import os

/// Requests live here only while the Store is resolving a download URL.
/// A new login or a different platform must never join an older request.
@MainActor
@Observable
final class DownloadResolutions<Output, Record> {
    struct Pending: Identifiable {
        let id = UUID()
        let name: String
        let target: DownloadTarget
        let login: AccountLogin
    }

    // All callers share a mutable manifest on the main actor. Send only
    // an actor-isolated reference through the continuation.
    @MainActor private final class Resolved {
        let record: Record
        init(_ record: Record) { self.record = record }
    }

    private struct Waiter {
        let id: UUID
        let fromHistory: Bool
        let selected: @MainActor () -> Bool
        let continuation: CheckedContinuation<Resolved, Error>
    }

    private(set) var pending: [Pending] = []
    @ObservationIgnored private var waiters: [UUID: [Waiter]] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]

    func removeAll() {
        for item in pending { cancel(item.id) }
    }

    func cancel(_ id: UUID) {
        tasks[id]?.cancel()
        finish(id, result: .failure(CancellationError()))
    }

    private func finish(_ id: UUID, result: Result<Record, Error>) {
        guard let callers = waiters.removeValue(forKey: id) else { return }
        tasks[id] = nil
        pending.removeAll { $0.id == id }
        let reply = result.map { Resolved($0) }
        for caller in callers {
            if caller.selected() {
                caller.continuation.resume(with: reply)
            } else {
                caller.continuation.resume(throwing: CancellationError())
            }
        }
    }

    private func leave(_ id: UUID, waiter: UUID) {
        guard let index = waiters[id]?.firstIndex(where: { $0.id == waiter }) else { return }
        let caller = waiters[id]?.remove(at: index)
        caller?.continuation.resume(throwing: CancellationError())
        if waiters[id]?.isEmpty == true { cancel(id) }
    }

    func resolve(
        _ target: DownloadTarget, login: AccountLogin, name: String,
        fromHistory: Bool = false, stillSelected: @escaping @MainActor () -> Bool = { true },
        load: @escaping @MainActor () async throws -> Output,
        commit: @escaping @MainActor (Output, Bool) throws -> Record
    ) async throws -> Record {
        try Task.checkCancellation()
        guard stillSelected() else { throw CancellationError() }
        let match = pending.first { $0.target.isSameRequest(as: target) && $0.login == login }
        let item = match ?? Pending(name: name, target: target, login: login)
        let waiterID = UUID()
        let canceled = OSAllocatedUnfairLock(initialState: false)
        let resolved: Resolved = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let waiter = Waiter(
                    id: waiterID, fromHistory: fromHistory,
                    selected: { !canceled.withLock { $0 } && stillSelected() }, continuation: continuation
                )
                waiters[item.id, default: []].append(waiter)
                guard match == nil else { return }
                pending.append(item)
                tasks[item.id] = Task {
                    do {
                        try Task.checkCancellation()
                        guard waiters[item.id]?.contains(where: { $0.selected() }) == true else { throw CancellationError() }
                        let output = try await load()
                        try Task.checkCancellation()
                        let active = waiters[item.id]?.filter { $0.selected() } ?? []
                        guard !active.isEmpty else { throw CancellationError() }
                        let record = try commit(output, active.contains(where: \.fromHistory))
                        finish(item.id, result: .success(record))
                    } catch {
                        finish(item.id, result: .failure(error))
                    }
                }
            }
        } onCancel: {
            canceled.withLock { $0 = true }
            Task { @MainActor in self.leave(item.id, waiter: waiterID) }
        }
        return resolved.record
    }
}
