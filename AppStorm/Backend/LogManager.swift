//
//  LogManager.swift
//  AppStorm
//
//  Created on 2026/2/20.
//

import Foundation
import Logging

/// Keeps the log of this launch in memory and in `Caches/Logs/current.log`.
/// At launch the previous files become `previous.log` / `stderr-previous.log`,
/// so after a crash the log of the crashed session can still be read (Settings
/// → Logs → Last Session). stderr is redirected to `stderr.log`, which records
/// what the Go runtime (ipatool) and the Swift runtime print when they crash.
final nonisolated class LogManager: Sendable {
    static let shared = LogManager()

    private static let maxMessages = 2000
    /// Caps the file of one session; the in-memory history is capped separately.
    private static let maxFileBytes = 8 << 20
    /// Separates records in the log file; messages can contain newlines.
    private static let recordSeparator = "\n\u{1E}\n"

    static let directory: URL = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs", isDirectory: true)
    private static var currentLog: URL { directory.appendingPathComponent("current.log") }
    private static var previousLog: URL { directory.appendingPathComponent("previous.log") }
    private static var currentStderr: URL { directory.appendingPathComponent("stderr.log") }
    private static var previousStderr: URL { directory.appendingPathComponent("stderr-previous.log") }

    private let messageQueue = DispatchQueue(label: "io.github.tirls.appstorm.log")
    // Confined to messageQueue, so a single formatter instance is safe to reuse.
    private nonisolated(unsafe) let timestampFormatter = ISO8601DateFormatter()
    private nonisolated(unsafe) var messages: [String] = []
    private nonisolated(unsafe) let file: FileHandle?
    private nonisolated(unsafe) var fileBytes = 0

    private init() {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: Self.currentLog.path) {
            FileManager.default.createFile(atPath: Self.currentLog.path, contents: nil)
        }
        file = try? FileHandle(forWritingTo: Self.currentLog)
        _ = try? file?.seekToEnd()
    }

    /// Call first thing at launch, before anything logs: keeps the previous
    /// session's files and sends stderr to this session's file.
    static func startSession() {
        let manager = FileManager.default
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        for (current, previous) in [(currentLog, previousLog), (currentStderr, previousStderr)] {
            try? manager.removeItem(at: previous)
            try? manager.moveItem(at: current, to: previous)
        }
        #if !DEBUG
            // Keep Xcode's console in debug builds.
            let descriptor = open(currentStderr.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
            if descriptor >= 0 {
                dup2(descriptor, STDERR_FILENO)
                close(descriptor)
            }
        #endif
    }

    func write(_ content: String) {
        messageQueue.async {
            let timestamp = self.timestampFormatter.string(from: Date())
            let logMessage = "[\(timestamp)]\n\(content)"
            self.messages.append(logMessage)
            // Cap retained history so a long-running session cannot grow memory
            // without bound.
            if self.messages.count > Self.maxMessages {
                self.messages.removeFirst(self.messages.count - Self.maxMessages)
            }
            if let file = self.file, self.fileBytes < Self.maxFileBytes {
                let data = Data((logMessage + Self.recordSeparator).utf8)
                try? file.write(contentsOf: data)
                self.fileBytes += data.count
            }
        }
    }

    func getMessages() -> [String] {
        messageQueue.sync { messages }
    }

    /// The log of the previous launch, with its stderr output (crash messages)
    /// as the last entry. Empty when there was no previous launch.
    func previousSession() -> [String] {
        var records = ((try? String(contentsOf: Self.previousLog, encoding: .utf8)) ?? "")
            .components(separatedBy: Self.recordSeparator)
            .filter { !$0.isEmpty }
        if let stderr = try? String(contentsOf: Self.previousStderr, encoding: .utf8),
           !stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            records.append("[stderr]\n" + stderr.suffix(64 * 1024))
        }
        return records
    }
}

struct LogManagerHandler: LogHandler {
    var logLevel: Logger.Level = .debug
    var metadata: Logger.Metadata = [:]
    let label: String

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(
        level: Logger.Level,
        message: Logger.Message,
        metadata _: Logger.Metadata?,
        source _: String,
        file _: String,
        function _: String,
        line _: UInt,
    ) {
        let text = "[\(level)] [\(label)] \(message)"
        Swift.print(text)
        LogManager.shared.write(text)
    }
}
