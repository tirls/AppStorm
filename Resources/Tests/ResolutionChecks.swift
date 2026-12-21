import Foundation

@main
@MainActor
struct ResolutionChecks {
    static let target = DownloadTarget(
        accountID: "a", region: "US", bundleID: "app", appID: 5, platform: "iPhone",
        version: "1.0", externalVersionID: "101"
    )

    static func main() async throws {
        let queue = DownloadResolutions<String, UUID>()
        let login = AccountLogin(accountID: "a")
        var reply: CheckedContinuation<String, Never>?
        var records: [UUID] = []
        func start(_ wanted: DownloadTarget) async throws -> UUID {
            try await queue.resolve(wanted, login: login, name: "Notes") {
                precondition(reply == nil, "More than one Store resolution")
                return await withCheckedContinuation { reply = $0 }
            } commit: { value, _ in
                precondition(value == "resolved")
                let id = UUID()
                records.append(id)
                return id
            }
        }
        let first = Task { try await start(target) }
        while reply == nil { await Task.yield() }
        let joined = AsyncStream<Void>.makeStream()
        let second = Task {
            var renamed = target
            renamed.version = "1"
            joined.continuation.finish()
            return try await start(renamed)
        }
        for await _ in joined.stream {}
        precondition(queue.pending.count == 1)
        reply!.resume(returning: "resolved")
        let ids = try await [first.value, second.value]
        precondition(records.count == 1 && ids == [records[0], records[0]] && queue.pending.isEmpty)

        for clearAll in [false, true] {
            reply = nil
            let canceled = Task { try await start(target) }
            while reply == nil { await Task.yield() }
            let old = reply!
            if clearAll { queue.removeAll() } else { queue.cancel(queue.pending[0].id) }
            do {
                _ = try await canceled.value
                fatalError("Removed request succeeded")
            } catch is CancellationError {}
            precondition(queue.pending.isEmpty)
            reply = nil
            let replacement = Task { try await start(target) }
            while reply == nil { await Task.yield() }
            old.resume(returning: "late")
            reply!.resume(returning: "resolved")
            _ = try await replacement.value
        }
        precondition(records.count == 3)

        reply = nil
        var kept = false
        var valid = true
        let invalid = Task {
            try await queue.resolve(target, login: login, name: "Notes", stillSelected: { valid }) {
                await withCheckedContinuation { reply = $0 }
            } commit: { _, protect in
                kept = protect
                return UUID()
            }
        }
        while reply == nil { await Task.yield() }
        let started = AsyncStream<Void>.makeStream()
        let history = Task {
            started.continuation.finish()
            return try await queue.resolve(target, login: login, name: "Notes", fromHistory: true) {
                fatalError("History started another request")
            } commit: { _, _ in fatalError("History committed twice") }
        }
        for await _ in started.stream {}
        valid = false
        reply!.resume(returning: "resolved")
        do {
            _ = try await invalid.value
            fatalError("Changed selection received a record")
        } catch is CancellationError {}
        _ = try await history.value
        precondition(kept)

        reply = nil
        let abandoned = Task { try await start(target) }
        while reply == nil { await Task.yield() }
        abandoned.cancel()
        await Task.yield()
        reply!.resume(returning: "resolved")
        do {
            _ = try await abandoned.value
            fatalError("The canceled caller started an unwanted transfer")
        } catch is CancellationError {}
        precondition(records.count == 3)

        reply = nil
        let leave = Task { try await start(target) }
        while reply == nil { await Task.yield() }
        let subscribed = AsyncStream<Void>.makeStream()
        let survivor = Task {
            subscribed.continuation.finish()
            return try await start(target)
        }
        for await _ in subscribed.stream {}
        leave.cancel()
        do {
            _ = try await leave.value
            fatalError("Cancelled subscriber received a record")
        } catch is CancellationError {}
        reply!.resume(returning: "resolved")
        let survivingID = try await survivor.value
        precondition(records.count == 4 && survivingID == records.last)

        var separate = [UUID]()
        var waiting: [CheckedContinuation<String, Never>] = []
        func request(_ selected: DownloadTarget, _ session: AccountLogin) -> Task<UUID, Error> {
            Task {
                try await queue.resolve(selected, login: session, name: "Notes") {
                    await withCheckedContinuation { waiting.append($0) }
                } commit: { _, _ in
                    let id = UUID()
                    separate.append(id)
                    return id
                }
            }
        }
        var different = target
        different.platform = "iPad"
        var next = target
        next.externalVersionID = "102"
        let requests = [request(target, login), request(target, AccountLogin(accountID: "a")),
                        request(different, login), request(next, login)]
        while waiting.count < 4 { await Task.yield() }
        for callback in waiting { callback.resume(returning: "resolved") }
        for request in requests { _ = try await request.value }
        precondition(Set(separate).count == 4 && queue.pending.isEmpty)

        do {
            _ = try await queue.resolve(target, login: login, name: "Notes") {
                throw URLError(.timedOut)
            } commit: { _, _ in fatalError("Failed lookup committed") }
            fatalError("Missing failure")
        } catch is URLError {}
        precondition(queue.pending.isEmpty)
        let expected = UUID()
        let retried = try await queue.resolve(target, login: login, name: "Notes") { "ok" } commit: { _, _ in expected }
        precondition(retried == expected)
        print("Concurrent download resolution checks passed.")
    }
}
