import Foundation

@main
@MainActor
private struct HistoryChecks {
    struct Account: Identifiable {
        let id = "alice@example.test"
    }

    static func main() async throws {
        await sparseSelectionSharesMetadata()
        await duplicateIdentifiersKeepFirstOccurrence()
        await staleCacheKeysCannotHideMissingVersions()
        await refreshRetainsMatchingMetadataAfterSuccess()
        await refreshFailureKeepsHistoryVisible()
        await failedVersionIsRetryableWithoutBlockingBatch()
        await licenseAndSessionErrorsStopTheBatch()
        try await reloginDiscardsPendingHistory()
        await leavingAndReopeningIgnoresOldResponses()
        await reopeningUsesSavedMetadataAfterPartialSuccess()
        await missingIdentifierCacheReusesRecoveredMetadata()
        print("History checks passed")
    }

    static func sparseSelectionSharesMetadata() async {
        let account = Account()
        var requests: [String] = []
        let history = VersionHistory(
            sessions: AccountSessions(accounts: [account]), accountID: account.id,
            versions: { _ in ["A", "B", "C", "D", "E", "F"] },
            metadata: { _, id in
                requests.append(id)
                return "Version \(id)"
            }
        )
        await history.load(.open)?.value
        precondition(history.items.count == 3 && !history.isComplete)
        await history.load(.version("E"))?.value
        await history.load(.next)?.value
        precondition(history.isComplete && history.items["E"] == "Version E")
        precondition(requests == ["A", "B", "C", "E", "D", "F"])
    }

    static func duplicateIdentifiersKeepFirstOccurrence() async {
        let history = VersionHistory(
            sessions: AccountSessions(accounts: [Account()]), accountID: Account().id,
            versions: { _ in ["B", "A", "B", "C", "A"] },
            metadata: { _, id in id }
        )
        await history.load(.open)?.value
        precondition(history.identifiers == ["B", "A", "C"] && history.isComplete)
    }

    static func staleCacheKeysCannotHideMissingVersions() async {
        for stale in [["old"], ["old", "older"]] {
            let history = VersionHistory(
                sessions: AccountSessions(accounts: [Account()]), accountID: Account().id,
                identifiers: ["A", "B", "A"],
                items: Dictionary(uniqueKeysWithValues: (["B"] + stale).map { ($0, "cached") }),
                versions: { _ in preconditionFailure("Already have IDs") },
                metadata: { _, id in "new \(id)" }
            )
            await history.load(.open)?.value
            precondition(history.identifiers == ["A", "B"] && !history.isComplete)
            await history.load(.next)?.value
            precondition(history.items == ["A": "new A", "B": "cached"] && history.isComplete)
        }
    }

    static func refreshRetainsMatchingMetadataAfterSuccess() async {
        let history = VersionHistory(
            sessions: AccountSessions(accounts: [Account()]), accountID: Account().id,
            identifiers: ["C", "B"], items: ["B": "cached B", "C": "cached C"],
            versions: { _ in ["A", "B"] },
            metadata: { _, id in "new \(id)" }
        )
        await history.load(.refresh)?.value
        precondition(history.identifiers == ["A", "B"])
        precondition(history.items == ["A": "new A", "B": "cached B"])
    }

    static func refreshFailureKeepsHistoryVisible() async {
        let started = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let history = VersionHistory(
            sessions: AccountSessions(accounts: [Account()]), accountID: Account().id,
            identifiers: ["A", "B"], items: ["B": "cached"],
            versions: { _ in
                started.continuation.finish()
                for await _ in resume.stream {}
                throw URLError(.timedOut)
            },
            metadata: { _, id in id }
        )
        let refresh = history.load(.refresh)
        for await _ in started.stream {}
        precondition(history.identifiers == ["A", "B"] && history.items["B"] == "cached")
        resume.continuation.finish()
        await refresh?.value
        precondition(history.identifiers == ["A", "B"] && history.items["B"] == "cached")
        precondition((history.error as? URLError)?.code == .timedOut)
    }

    static func failedVersionIsRetryableWithoutBlockingBatch() async {
        var fail = true
        let history = VersionHistory(
            sessions: AccountSessions(accounts: [Account()]), accountID: Account().id,
            versions: { _ in ["A", "B", "C", "D"] },
            metadata: { _, id in
                if fail && id == "B" {
                    fail = false
                    throw URLError(.timedOut)
                }
                return id
            }
        )
        await history.load(.open)?.value
        precondition(history.items == ["A": "A", "C": "C"] && history.error != nil)
        precondition(history.retryable == ["B"])
        await history.load(.version("B"))?.value
        precondition(history.retryable.isEmpty)
        precondition(history.items["B"] == "B" && history.error == nil && !history.isComplete)
        await history.load(.next)?.value
        precondition(history.isComplete)
    }

    static func licenseAndSessionErrorsStopTheBatch() async {
        enum StoreError: Error { case licenseRequired, expired }
        for rejection in [StoreError.licenseRequired, .expired] {
            let sessions = AccountSessions(accounts: [Account()], isExpired: { $0 as? StoreError == .expired })
            let history = VersionHistory(
                sessions: sessions, accountID: Account().id,
                versions: { _ in ["A", "B", "C"] },
                metadata: { _, id in
                    if id == "B" { throw rejection }
                    return id
                },
                stopsBatch: { $0 is StoreError }
            )
            await history.load(.open)?.value
            precondition(history.items == ["A": "A"] && history.error as? StoreError == rejection)
            precondition(sessions.expiredSessionIDs.isEmpty == (rejection == .licenseRequired))
        }
    }

    static func reloginDiscardsPendingHistory() async throws {
        let sessions = AccountSessions(accounts: [Account()])
        let started = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let history = VersionHistory(
            sessions: sessions, accountID: Account().id,
            versions: { _ in ["A"] },
            metadata: { _, id in
                started.continuation.finish()
                for await _ in resume.stream {}
                return id
            }
        )
        let pending = history.load(.open)
        for await _ in started.stream {}
        sessions.delete(id: Account().id)
        try await sessions.signIn(email: Account().id) { Account() }
        resume.continuation.finish()
        await pending?.value
        precondition(history.items.isEmpty && history.error == nil)
    }

    static func leavingAndReopeningIgnoresOldResponses() async {
        let started = AsyncStream<Void>.makeStream()
        var pending: CheckedContinuation<[String], Error>?
        let history = VersionHistory(
            sessions: AccountSessions(accounts: [Account()]), accountID: Account().id, readOnly: true,
            versions: { _ in
                if pending != nil { return ["current"] }
                return try await withCheckedThrowingContinuation {
                    pending = $0
                    started.continuation.finish()
                }
            },
            metadata: { _, id in id }
        )
        let first = history.load(.open)
        for await _ in started.stream {}
        precondition(history.loading && history.load(.open) == nil)
        history.cancel()
        precondition(!history.loading)
        await history.load(.open)?.value
        pending!.resume(returning: ["stale"])
        await first?.value
        precondition(history.items == ["current": "current"] && history.error == nil && !history.loading)
    }

    static func reopeningUsesSavedMetadataAfterPartialSuccess() async {
        var identifiers: [String] = []
        var items: [String: String] = [:]
        var fetched: [String] = []
        func openPage() -> VersionHistory<Account, String> {
            VersionHistory(
                sessions: AccountSessions(accounts: [Account()]), accountID: Account().id,
                identifiers: identifiers, items: items,
                versions: { _ in ["A", "B", "C", "D"] },
                metadata: { _, id in
                    fetched.append(id)
                    if id == "B" && fetched.count == 2 { throw URLError(.timedOut) }
                    return id
                },
                save: {
                    identifiers = $0
                    items = $1
                }
            )
        }
        await openPage().load(.open)?.value
        let page = openPage()
        await page.load(.open)?.value
        precondition(page.items == ["A": "A", "C": "C"] && !page.isComplete)
        await page.load(.next)?.value
        precondition(page.isComplete && fetched == ["A", "B", "C", "B", "D"])
    }

    static func missingIdentifierCacheReusesRecoveredMetadata() async {
        let history = VersionHistory(
            sessions: AccountSessions(accounts: [Account()]), accountID: Account().id,
            items: ["B": "cached", "old": "stale"],
            versions: { _ in ["A", "B"] },
            metadata: { _, id in "new \(id)" }
        )
        await history.load(.open)?.value
        precondition(history.identifiers == ["A", "B"] && history.items == ["A": "new A", "B": "cached"])
    }
}
