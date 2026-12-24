import Foundation
import Digger

@main
@MainActor
struct DiggerChecks {
    static func main() async throws {
        let workspace = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let cache = URL(fileURLWithPath: "io.github.tirls.AppStorm.Transfers".cacheDir)
        precondition(cache.path.hasPrefix(workspace.path + "/"))
        let root = URL(string: "http://127.0.0.1:" + CommandLine.arguments[1])!
        let source = URL(string: "/one/app.ipa?token=a%2Fb", relativeTo: root)!.absoluteURL
        let old = URL(fileURLWithPath: source.absoluteString.sha1().tmpDir)
        try Data("old temporary file".utf8).write(to: old, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: old) }
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data("old cache".utf8).write(to: cache.appendingPathComponent(source.lastPathComponent))

        let transport = DiggerTransport()
        let staging = workspace.appendingPathComponent("first.ipa")
        try await withCheckedThrowingContinuation { continuation in
            _ = transport.start(source, staging: staging) { event in
                if case let .finished(result) = event { continuation.resume(with: result) }
            }
        }
        let bytes = try Data(contentsOf: staging)
        let partial = try Data(contentsOf: old)
        precondition(bytes == Data("original".utf8) && partial == Data("old temporary file".utf8))
        let late = workspace.appendingPathComponent("unowned.ipa")
        do {
            try await withCheckedThrowingContinuation { continuation in
                _ = transport.start(root.appendingPathComponent("late/cache.ipa"), staging: late) { event in
                    if case let .finished(result) = event { continuation.resume(with: result) }
                }
            }
            preconditionFailure("Cache appeared after the request and must not be accepted")
        } catch {
            precondition(!FileManager.default.fileExists(atPath: late.path))
        }
        let broken = workspace.appendingPathComponent("failure.ipa")
        var partialPath: String?
        do {
            try await withCheckedThrowingContinuation { continuation in
                _ = transport.start(root.appendingPathComponent("broken/fail.ipa"), staging: broken) { event in
                    if case .progress = event, partialPath == nil, let task = DiggerManager.shared.obtainAllTasks().first {
                        partialPath = task.absoluteString.sha1().tmpDir
                        FileManager.default.createFile(atPath: workspace.appendingPathComponent("broken").path, contents: nil)
                    }
                    if case let .finished(result) = event { continuation.resume(with: result) }
                }
            }
            preconditionFailure("An incomplete response is not a download")
        } catch {
            let path = partialPath!
            let leftOver = FileManager.default.fileExists(atPath: path)
            if leftOver { try FileManager.default.removeItem(atPath: path) }
            precondition(!leftOver && !FileManager.default.fileExists(atPath: broken.path))
        }
        for action in ["resume", "cancel"] {
            let file = workspace.appendingPathComponent(action + ".ipa")
            let source = root.appendingPathComponent(action + "/large.ipa")
            let stream = AsyncStream<TransferEvent>.makeStream()
            let control = transport.start(source, staging: file) { stream.continuation.yield($0) }
            var paused = false
            for await event in stream.stream {
                if case .progress = event, !paused {
                    paused = true
                    control.pause()
                    if action == "resume" { control.resume() } else { control.cancel() }
                    FileManager.default.createFile(atPath: workspace.appendingPathComponent(action).path, contents: nil)
                }
                if case let .finished(result) = event {
                    stream.continuation.finish()
                    precondition(paused)
                    switch result {
                    case .success:
                        let data = try Data(contentsOf: file)
                        precondition(action == "resume" && data.count == 524288 && data.last == 33)
                    case .failure:
                        precondition(action == "cancel" && !FileManager.default.fileExists(atPath: file.path))
                    }
                }
            }
        }

        let queue = TransferQueue(transport: transport)
        let complete = AsyncStream<URL>.makeStream()
        for (offset, path) in ["a/copy.ipa", "a/copy.ipa", "b/copy.ipa"].enumerated() {
            let destination = workspace.appendingPathComponent("copy" + String(offset + 1))
            queue.submit(id: UUID(), url: root.appendingPathComponent(path), destination: destination, prepare: { _ in }) { event in
                switch event {
                case .completed: complete.continuation.yield(destination)
                case let .failed(error): preconditionFailure(error.localizedDescription)
                default: break
                }
            }
        }
        var finished = Set<URL>()
        for await destination in complete.stream {
            let contents = try String(contentsOf: destination, encoding: .utf8)
            precondition(contents == destination.lastPathComponent)
            finished.insert(destination)
            if finished.count == 3 { break }
        }
        print("Digger loopback checks passed")
    }
}
