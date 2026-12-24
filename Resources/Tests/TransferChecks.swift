import Foundation

@MainActor
private final class Transport: PackageTransport {
    struct Request {
        let url: URL
        let staging: URL
        let send: @MainActor @Sendable (TransferEvent) -> Void

        @MainActor func succeed(_ text: String) throws {
            try Data(text.utf8).write(to: staging)
            send(.finished(.success(())))
        }
    }
    var requests: [Request] = []

    func start(
        _ url: URL, staging: URL, event: @escaping @MainActor @Sendable (TransferEvent) -> Void
    ) -> TransferControl {
        requests.append(Request(url: url, staging: staging, send: event))
        return TransferControl(pause: {}, resume: {}, cancel: {})
    }
}

@main
@MainActor
struct TransferChecks {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = URL(string: "https://example.test/asset.ipa")!
        let transport = Transport()
        let queue = TransferQueue(transport: transport)
        let file = directory.appendingPathComponent("test.ipa")
        var completed = 0
        let done = AsyncStream<Void>.makeStream()
        queue.submit(id: UUID(), url: url, destination: file) { staging in
            let raw = try String(contentsOf: staging, encoding: .utf8)
            try Data((raw + "-signed").utf8).write(to: staging)
        } notify: { event in
            switch event {
            case .completed:
                completed += 1
                done.continuation.finish()
            case let .failed(error):
                fatalError("Transfer failed: \(error)")
            default: break
            }
        }
        let attempt = transport.requests[0]
        try attempt.succeed("package")
        attempt.send(.finished(.failure(URLError(.cancelled))))
        attempt.send(.finished(.success(())))
        for await _ in done.stream {}
        let signed = try String(contentsOf: file, encoding: .utf8)
        precondition(signed == "package-signed" && completed == 1)

        let id = UUID()
        let second = directory.appendingPathComponent("second.ipa")
        let signing = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        queue.submit(id: id, url: url, destination: second) { _ in
            signing.continuation.finish()
            for await _ in release.stream {}
        } notify: { update in
            if case .completed = update { fatalError("Deleted download was published") }
        }
        let late = transport.requests.last!
        try late.succeed("old")
        for await _ in signing.stream {}
        queue.cancel(id: id)
        release.continuation.finish()
        let replaced = AsyncStream<Void>.makeStream()
        queue.submit(id: id, url: url, destination: second) { _ in } notify: { update in
            if case .completed = update { replaced.continuation.finish() }
            if case .failed = update { fatalError("Old attempt interfered") }
        }
        late.send(.finished(.failure(URLError(.timedOut))))
        try transport.requests.last!.succeed("new")
        for await _ in replaced.stream {}
        let bytes = try String(contentsOf: second, encoding: .utf8)
        precondition(bytes == "new")
        for _ in 0..<100 where FileManager.default.fileExists(atPath: late.staging.path) {
            try await Task.sleep(for: .milliseconds(2))
        }
        precondition(!FileManager.default.fileExists(atPath: late.staging.path))

        let other = URL(string: "https://another.test/ASSET.ipa")!
        let shared = Transport()
        let isolated = TransferQueue(transport: shared)
        let firstOwner = UUID()
        let lastOwner = UUID()
        let published = AsyncStream<Void>.makeStream()
        for (owner, source) in [(firstOwner, url), (UUID(), url), (lastOwner, other)] {
            isolated.submit(id: owner, url: source, destination: directory.appendingPathComponent(owner.uuidString)) { _ in
            } notify: { event in
                if case .completed = event { published.continuation.yield() }
            }
        }
        precondition(shared.requests.count == 1)
        isolated.cancel(id: firstOwner)
        precondition(shared.requests.count == 1, "Wait until Digger releases the path")
        shared.requests[0].send(.finished(.failure(URLError(.cancelled))))
        precondition(shared.requests.count == 2)
        try shared.requests[1].succeed("account b")
        precondition(shared.requests.count == 3)
        try shared.requests[2].succeed("other host")
        var iterator = published.stream.makeAsyncIterator()
        _ = await iterator.next()
        _ = await iterator.next()
        let last = try String(contentsOf: directory.appendingPathComponent(lastOwner.uuidString), encoding: .utf8)
        precondition(last == "other host" && Set(shared.requests.map(\.staging)).count == 3)

        let backend = Transport()
        let limited = TransferQueue(transport: backend)
        let ids = (1...6).map { _ in UUID() }
        var started = [Int]()
        for (index, id) in ids.enumerated() {
            let source = URL(string: "https://host\(index).test/file\(index).ipa")!
            limited.submit(id: id, url: source, destination: directory.appendingPathComponent(id.uuidString)) { _ in
            } notify: { event in
                if case .started = event { started.append(index) }
            }
        }
        precondition(started == [0,1,2])
        limited.pause(id: ids[0])
        precondition(started == [0,1,2,3])
        limited.resume(id: ids[0])
        precondition(started == [0,1,2,3])
        backend.requests[1].send(.finished(.failure(URLError(.timedOut))))
        precondition(started == [0,1,2,3,4])
        limited.cancel(id: ids[2])
        backend.requests[2].send(.finished(.failure(URLError(.cancelled))))
        precondition(started == [0,1,2,3,4,5])
        backend.requests[3].send(.finished(.failure(URLError(.timedOut))))
        precondition(started == [0,1,2,3,4,5,0] && backend.requests.count == 6)
        limited.submit(id: UUID(), url: url, destination: file) { _ in
            fatalError("Cleared work was prepared")
        } notify: { _ in fatalError("Cleared work was dispatched") }
        limited.cancelAll()
        for pending in backend.requests {
            pending.send(.finished(.failure(URLError(.cancelled))))
        }
        precondition(backend.requests.count == 6)

        let duplicates = Transport()
        let conflicts = TransferQueue(transport: duplicates)
        let paused = UUID()
        conflicts.submit(id: paused, url: url, destination: file) { _ in } notify: { _ in }
        conflicts.pause(id: paused)
        conflicts.submit(id: UUID(), url: other, destination: second) { _ in } notify: { _ in }
        precondition(duplicates.requests.count == 1)
        duplicates.requests[0].send(.finished(.failure(URLError(.cancelled))))
        precondition(duplicates.requests.count == 2)
        conflicts.cancelAll()
        print("Transfer ownership, cancellation and scheduling checks passed.")
    }
}
