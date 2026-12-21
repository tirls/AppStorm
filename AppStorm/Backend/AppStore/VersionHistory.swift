import Foundation
import Observation

@MainActor
@Observable
final class VersionHistory<Account: Identifiable, Metadata> where Account.ID == String {
    enum Request: Equatable {
        case open
        case refresh
        case next
        case version(String)
    }

    private let sessions: AccountSessions<Account>
    private let accountID: String?
    private let readOnly: Bool
    private let save: ([String], [String: Metadata]) -> Void
    private let stopsBatch: (Error) -> Bool
    private let versions: @MainActor (inout Account) async throws -> [String]
    private let metadata: @MainActor (inout Account, String) async throws -> Metadata

    private(set) var identifiers: [String] = []
    private(set) var retryable = Set<String>()
    private(set) var items: [String: Metadata] = [:]

    private var task: Task<Void, Never>?
    var loading: Bool { task != nil }
    var error: Error?

    var isComplete: Bool {
        identifiers.allSatisfy { items[$0] != nil }
    }

    init(
        sessions: AccountSessions<Account>, accountID: String?, readOnly: Bool = false,
        identifiers: [String] = [], items: [String: Metadata] = [:],
        versions: @escaping @MainActor (inout Account) async throws -> [String],
        metadata: @escaping @MainActor (inout Account, String) async throws -> Metadata,
        stopsBatch: @escaping (Error) -> Bool = { _ in false },
        save: @escaping ([String], [String: Metadata]) -> Void = { _, _ in }
    ) {
        self.sessions = sessions
        self.accountID = accountID
        self.readOnly = readOnly
        self.stopsBatch = stopsBatch
        self.save = save
        self.versions = versions
        self.metadata = metadata
        self.items = items
        // The two cache files are independent. A missing ID file can be rebuilt
        // without downloading matching metadata again.
        if !identifiers.isEmpty { replaceIdentifiers(identifiers) }
    }

    private func replaceIdentifiers(_ ids: [String]) {
        var seen = Set<String>()
        identifiers = ids.filter { seen.insert($0).inserted }
        retryable.formIntersection(seen)
        items = items.filter { seen.contains($0.key) }
    }

    func cancel() {
        task?.cancel()
        task = nil
        error = nil
    }

    @discardableResult
    func load(_ request: Request) -> Task<Void, Never>? {
        guard !loading, let accountID, let login = sessions.login(for: accountID) else { return nil }
        if request == .open, !identifiers.isEmpty, !items.isEmpty { return nil }
        error = nil
        task = Task {
            defer { if !Task.isCancelled { task = nil } }
            do {
                if request == .refresh || (request == .open && identifiers.isEmpty) {
                    try await sessions.withAccount(login: login, readOnly: readOnly, versions) { _, ids in
                        replaceIdentifiers(ids)
                        save(identifiers, items)
                    }
                }
                let candidates: [String]
                if case let .version(id) = request {
                    guard identifiers.contains(id), items[id] == nil else { return }
                    candidates = [id]
                } else {
                    candidates = Array(identifiers.lazy.filter { self.items[$0] == nil }.prefix(3))
                }
                var failure: Error?
                for id in candidates {
                    do {
                        try await sessions.withAccount(login: login, readOnly: readOnly) { account in
                            try await metadata(&account, id)
                        } commit: { _, value in
                            retryable.remove(id)
                            items[id] = value
                            save(identifiers, items)
                        }
                    } catch {
                        if error is CancellationError || stopsBatch(error) { throw error }
                        guard !Task.isCancelled, sessions.isCurrent(login) else { return }
                        retryable.insert(id)
                        failure = error
                    }
                }
                guard !Task.isCancelled, sessions.isCurrent(login) else { return }
                if let failure { error = failure }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), sessions.isCurrent(login) else { return }
                self.error = error
            }
        }
        return task
    }
}
