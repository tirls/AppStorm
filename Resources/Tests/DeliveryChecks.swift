import Foundation

@main
enum DeliveryChecks {
    static func main() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(0 ..< 12).write(to: file)
        try fullPackageSentOnce(file)
        try outOfOrderRanges(file)
        try gapRequiresValidResponse(file)
        try failedResponseRetried(file)
        try independentAttemptsAndFiles(file)
        print("OTA package delivery checks passed.")
    }

    static func fullPackageSentOnce(_ file: URL) throws {
        var attempt = PackageDelivery()
        let response = PackageDelivery.Response(file: try .init(file), status: 200, count: 12)
        precondition(attempt.finish(response, result: .success(())))
        guard case .sent = attempt.status else { fatalError("Expected the package to be sent") }
        precondition(!attempt.finish(response, result: .success(())))
    }

    static func outOfOrderRanges(_ file: URL) throws {
        var attempt = PackageDelivery()
        let tail = PackageDelivery.Response(file: try .init(file), status: 206, count: 4, contentRange: (8, 11, 12))
        let first = PackageDelivery.Response(file: try .init(file), status: 206, count: 8, contentRange: (0, 7, 12))
        precondition(!attempt.finish(tail, result: .success(())))
        precondition(attempt.finish(first, result: .success(())))
    }

    static func gapRequiresValidResponse(_ file: URL) throws {
        var attempt = PackageDelivery()
        func send(_ start: Int, _ end: Int, count: Int, total: Int = 12) throws -> Bool {
            let response = PackageDelivery.Response(file: try .init(file), status: 206, count: count, contentRange: (start, end, total))
            return attempt.finish(response, result: .success(()))
        }
        let partials = try [
            send(0, 4, count: 5),
            send(0, 4, count: 5),
            send(2, 6, count: 5),
            send(8, 11, count: 4),
            send(7, 8, count: 1),
            send(7, 7, count: 1, total: 13),
            send(7, 12, count: 6),
            send(7, 7, count: 1),
        ]
        precondition(partials == [false, false, false, false, false, false, false, true])
    }

    static func failedResponseRetried(_ file: URL) throws {
        var attempt = PackageDelivery()
        let head = PackageDelivery.Response(file: try .init(file), status: 206, count: 4, contentRange: (0, 3, 12))
        let rest = PackageDelivery.Response(file: try .init(file), status: 206, count: 8, contentRange: (4, 11, 12))
        let failure: Result<Void, Error> = .failure(URLError(.networkConnectionLost))
        precondition(!attempt.finish(head, result: .success(())))
        precondition(!attempt.finish(rest, result: failure))
        guard case .failed = attempt.status else { fatalError("Expected the transfer error") }
        attempt.startPayload()
        guard case .sendingPayload = attempt.status else { fatalError("Expected a retry") }
        precondition(attempt.finish(rest, result: .success(())))
        attempt.startManifest()
        attempt.startPayload()
        precondition(!attempt.finish(head, result: failure))
        guard case .sent = attempt.status else { fatalError("Lost the delivery result") }
    }

    static func independentAttemptsAndFiles(_ file: URL) throws {
        var first = PackageDelivery()
        var second = PackageDelivery()
        let head = PackageDelivery.Response(file: try .init(file), status: 206, count: 6, contentRange: (0, 5, 12))
        let tail = PackageDelivery.Response(file: try .init(file), status: 206, count: 6, contentRange: (6, 11, 12))
        precondition(!first.finish(head, result: .success(())))
        precondition(!second.finish(tail, result: .success(())))
        precondition(first.finish(tail, result: .success(())))
        try Data(12 ..< 24).write(to: file, options: .atomic)
        let replacementHead = PackageDelivery.Response(file: try .init(file), status: 206, count: 6, contentRange: (0, 5, 12))
        let replacementTail = PackageDelivery.Response(file: try .init(file), status: 206, count: 6, contentRange: (6, 11, 12))
        precondition(!second.finish(replacementHead, result: .success(())))
        precondition(second.finish(replacementTail, result: .success(())))
    }
}
