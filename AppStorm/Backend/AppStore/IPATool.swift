//
//  IPATool.swift
//  AppStorm
//
//  Store authentication and download requests through ipatool's local Store AMD
//  and kbsync implementation. Available only in builds that ran
//  Resources/Scripts/build.ipatool.sh (iOS devices); other builds keep the
//  ApplePackage store path.
//

import ApplePackage
import Foundation

#if ASSPP_IPATOOL
    import IPAToolBridge
#endif

/// The ipatool session data Apple returns at sign-in.
struct IPAToolAccount: Codable, Hashable, Sendable {
    var email: String
    var passwordToken: String?
    var directoryServicesIdentifier: String?
    var name: String?
    var storeFront: String?
    var password: String?
    var pod: String?
}

enum IPAToolError: LocalizedError, Equatable {
    case unavailable
    case authCodeRequired
    case passwordTokenExpired
    case licenseRequired
    case canceled
    case failed(code: String, message: String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            String(localized: "This build does not include the ipatool Store engine.")
        case .authCodeRequired:
            String(localized: "A verification code is required. Enter the code sent to your trusted device.")
        case .passwordTokenExpired:
            String(localized: "The account session expired. Sign in to this account again.")
        case .licenseRequired:
            String(localized: "This account does not have a license for this app. Acquire a license first.")
        case .canceled:
            String(localized: "The request was canceled.")
        case let .failed(code, message):
            Self.describe(code: code, message: message)
        }
    }

    /// The bridge's error code, for callers that treat some failures as success.
    var code: String? {
        if case let .failed(code, _) = self { return code }
        return nil
    }

    /// Turns ipatool's English error text into an explanation with a next step.
    /// The original text is kept on a second line for diagnosis, except where
    /// the code alone says everything.
    private static func describe(code: String, message: String) -> String {
        switch code {
        case "licenseAlreadyExists":
            return String(localized: "This account already owns a license for this app. You can download it directly.")
        case "subscriptionRequired":
            return String(localized: "This app requires a subscription (for example Apple Arcade), so a free license cannot be acquired.")
        case "temporarilyUnavailable":
            return String(localized: "This app is temporarily unavailable in this region. Try again later or use an account from another region.")
        case "appNotFound":
            return String(localized: "The app was not found in this region's App Store. It may have been removed or is not offered in this region.")
        case "invalidRequest":
            return String(localized: "App Storm sent an invalid request. Export the log from Settings and report it.")
        case "invalidResponse", "invalidPackage":
            return message // already localized by IPATool.swift
        default:
            break
        }

        let lowered = message.lowercased()
        let summary: String
        func contains(_ needles: String...) -> Bool { needles.contains { lowered.contains($0) } }

        if contains("account is disabled") {
            summary = String(localized: "This Apple ID is disabled or locked. Unlock it at iforgot.apple.com, then try again.")
        } else if contains("did not complete verification") {
            summary = String(localized: "Apple did not accept the verification code. Request a new six-digit code and try again.")
        } else if contains("six digits") {
            summary = String(localized: "The verification code must be exactly six digits.")
        } else if contains("rate limited", "requested a wait longer") {
            summary = String(localized: "Apple is limiting sign-in attempts. Wait a while before trying again.")
        } else if contains("no usable authentication response") {
            summary = String(localized: "Apple did not return a usable sign-in response. Try again later, or from another network (for example with your proxy or VPN turned off).")
        } else if contains("terms") {
            summary = String(localized: "The updated App Store terms could not be accepted automatically. Sign in to the App Store on an Apple device with this account, accept the terms, then try again.")
        } else if contains("storefront") {
            summary = String(localized: "The account's region does not match this store and could not be corrected automatically. Sign in to this account again, then retry.")
        } else if contains("paid apps") {
            summary = String(localized: "Only free apps can be licensed here. Buy paid apps in the App Store first.")
        } else if contains("sap assets", "apple components", "remote image", "restore image") {
            summary = String(localized: "Downloading the Apple components failed. Check the network and try again; the first use downloads several hundred MB.")
        } else if contains("deadline exceeded", "timeout", "timed out", "connection reset", "connection refused",
                           "no such host", "network is unreachable", "tls handshake", "broken pipe", "unexpected eof")
        {
            summary = String(localized: "The network connection failed or timed out. Check the network and try again.")
        } else if contains("failed to purchase app", "something went wrong") {
            summary = String(localized: "The App Store rejected the request without giving a reason. Try again later.")
        } else if let range = message.range(of: "received error: ") {
            let storeMessage = String(message[range.upperBound...])
            return String(localized: "The App Store returned: \(storeMessage)")
        } else {
            summary = String(localized: "The request failed.")
        }
        return summary + "\n" + String(localized: "Details: \(message)")
    }
}

enum IPATool {
    struct ResolvedDownload: Decodable {
        struct Signature: Decodable {
            var id: Int64
            var data: Data
        }

        var url: String
        var md5: String?
        var sinfs: [Signature]
        var metadata: Data
        var platform: String
    }

    struct VersionList: Decodable {
        var versions: [String]
        var latest: String
    }

    struct VersionInfo: Decodable {
        var displayVersion: String
        var releaseDate: String
    }

    static var isAvailable: Bool {
        #if ASSPP_IPATOOL
            true
        #else
            false
        #endif
    }

    /// State lives in Application Support, outside Documents and iCloud backups.
    static let stateDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("IPATool", isDirectory: true)
    }()

    static func configure(deviceIdentifier: String) {
        guard isAvailable else { return }
        do {
            try prepareStateDirectory()
            struct Request: Encodable {
                var stateDirectory: String
                var deviceIdentifier: String
            }
            let _: Empty = try invoke("configure", Request(stateDirectory: stateDirectory.path, deviceIdentifier: deviceIdentifier))
            logger.info("ipatool Store engine configured")
            startLogPump()
        } catch {
            logger.error("ipatool Store engine configuration failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Operations

    static func login(email: String, password: String, code: String) async throws -> IPAToolAccount {
        struct Request: Encodable {
            var email: String
            var password: String
            var authCode: String
        }
        var account: IPAToolAccount = try await run("login", Request(email: email, password: password, authCode: code))
        // The password is used for this sign-in only. When the session expires
        // the user signs in again instead of App Storm replaying a saved password.
        account.password = nil
        if account.email.isEmpty {
            account.email = email
        }
        return account
    }

    static func resolveDownload(account: IPAToolAccount, package: AppStore.AppPackage) async throws -> DownloadOutput {
        let resolved: ResolvedDownload = try await run(
            "resolveDownload",
            ProductRequest(account: account, package: package, versionID: package.externalVersionID),
        )
        return try downloadOutput(resolved, email: account.email)
    }

    static func versions(account: IPAToolAccount, package: AppStore.AppPackage) async throws -> [String] {
        let list: VersionList = try await run("listVersions", ProductRequest(account: account, package: package, versionID: nil))
        return list.versions
    }

    static func versionMetadata(account: IPAToolAccount, package: AppStore.AppPackage, versionID: String) async throws -> VersionMetadata {
        let info: VersionInfo = try await run("versionMetadata", ProductRequest(account: account, package: package, versionID: versionID))
        guard let date = ISO8601DateFormatter().date(from: info.releaseDate) else {
            throw IPAToolError.failed(code: "invalidResponse", message: String(localized: "Apple returned incomplete version information."))
        }
        return VersionMetadata(displayVersion: info.displayVersion, releaseDate: date)
    }

    static func purchase(account: IPAToolAccount, package: AppStore.AppPackage) async throws {
        let _: Empty = try await run("purchase", ProductRequest(account: account, package: package, versionID: nil))
    }

    /// Cache and download state of the Apple components ipatool emulates.
    struct AssetsStatus: Decodable, Equatable {
        var cached: Bool
        var loaded: Bool
        var downloading: Bool
        /// Bytes transferred so far. The total is not known in advance: ipatool
        /// reads only the parts of Apple's restore image it needs.
        var fetched: Int64
        var cacheBytes: Int64
        var error: String?
    }

    /// Cheap enough to poll every second; returns nil without the bridge.
    static func assetsStatus() -> AssetsStatus? {
        guard isAvailable else { return nil }
        struct Request: Encodable {}
        return try? invoke("assetsStatus", Request())
    }

    /// Downloads and verifies the Apple components now instead of at sign-in.
    static func prepareAssets() async throws {
        struct Request: Encodable { var requestId = UUID().uuidString }
        let _: Empty = try await run("prepareAssets", Request())
    }

    /// The ipatool commit linked into this build, or nil without the bridge.
    static let linkedRevision: String? = {
        guard isAvailable else { return nil }
        struct Request: Encodable {}
        struct About: Decodable { var ipatoolRevision: String }
        let about: About? = try? invoke("about", Request())
        return about?.ipatoolRevision
    }()

    static func forget(email: String) {
        guard isAvailable else { return }
        struct Request: Encodable { var email: String }
        do {
            let _: Empty = try invoke("forget", Request(email: email))
        } catch {
            logger.error("ipatool failed to remove account state: \(error.localizedDescription)")
        }
    }

    // MARK: - Request shapes

    private struct Empty: Decodable {}

    private struct ProductRequest: Encodable {
        struct App: Encodable {
            var id: Int64
            var bundleId: String
        }

        var requestId = UUID().uuidString
        var account: IPAToolAccount
        var app: App
        var platform: String
        var versionId: String?

        init(account: IPAToolAccount, package: AppStore.AppPackage, versionID: String?) {
            self.account = account
            app = App(id: package.software.id, bundleId: package.software.bundleID)
            platform = switch package.entityType ?? .iPhone {
            case .iPhone: "iphone"
            case .iPad: "ipad"
            case .appleTV: "appletv"
            }
            versionId = versionID.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    private static func downloadOutput(_ resolved: ResolvedDownload, email: String) throws -> DownloadOutput {
        let invalid = IPAToolError.failed(
            code: "invalidPackage",
            message: String(localized: "Apple returned incomplete or mismatched package information."),
        )
        guard let url = URL(string: resolved.url), url.scheme == "https" || url.scheme == "http", url.host != nil,
              !resolved.sinfs.isEmpty,
              var metadata = try PropertyListSerialization.propertyList(from: resolved.metadata, format: nil) as? [String: Any],
              let version = metadata["bundleShortVersionString"] as? String,
              let build = metadata["bundleVersion"] as? String
        else { throw invalid }
        metadata["apple-id"] = email
        metadata["userName"] = email
        return try DownloadOutput(
            downloadURL: resolved.url,
            sinfs: resolved.sinfs.map { Sinf(id: $0.id, sinf: $0.data) },
            bundleShortVersionString: version,
            bundleVersion: build,
            iTunesMetadata: PropertyListSerialization.data(fromPropertyList: metadata, format: .binary, options: 0),
        )
    }

    // MARK: - Transport

    private struct Response<Output: Decodable>: Decodable {
        struct Failure: Decodable {
            var code: String
            var message: String
        }

        var ok: Bool
        var result: Output?
        var error: Failure?
    }

    private static func prepareStateDirectory() throws {
        var directory = stateDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: directory.path,
            )
        #endif
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
    }

    /// Runs a blocking bridge call off the cooperative pool and forwards
    /// Swift task cancellation to the Go context.
    private static func run<Output: Decodable>(_ operation: String, _ request: some Encodable) async throws -> Output {
        guard isAvailable else { throw IPAToolError.unavailable }
        let body = try JSONEncoder().encode(request)
        let requestID = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["requestId"] as? String
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let start = Date()
                    let result = Result<Output, Error> {
                        try decode(operation: operation, response: call(operation: operation, body: body))
                    }
                    logResourceUsage(operation: operation, since: start)
                    continuation.resume(with: result)
                }
            }
        } onCancel: {
            if let requestID { cancel(requestID: requestID) }
        }
    }

    /// Store operations run Apple components in Unicorn, which is costly on
    /// iOS: log each operation's duration with the app's memory footprint, its
    /// peak and its virtual address space, which Unicorn's buffers fill first.
    private static func logResourceUsage(operation: String, since start: Date) {
        let seconds = Date().timeIntervalSince(start)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else {
            logger.info("ipatool \(operation) took \(String(format: "%.1f", seconds)) s")
            return
        }
        let megabytes = { (bytes: UInt64) in bytes >> 20 }
        logger.info("ipatool \(operation) took \(String(format: "%.1f", seconds)) s; footprint \(megabytes(info.phys_footprint)) MB, peak \(megabytes(UInt64(max(info.ledger_phys_footprint_peak, 0)))) MB, virtual \(megabytes(info.virtual_size)) MB")
    }

    private static func invoke<Output: Decodable>(_ operation: String, _ request: some Encodable) throws -> Output {
        guard isAvailable else { throw IPAToolError.unavailable }
        return try decode(operation: operation, response: call(operation: operation, body: JSONEncoder().encode(request)))
    }

    private static func decode<Output: Decodable>(operation: String, response: Data) throws -> Output {
        let decoded = try JSONDecoder().decode(Response<Output>.self, from: response)
        if decoded.ok, let result = decoded.result {
            return result
        }
        let failure = decoded.error ?? .init(code: "failed", message: "empty response")
        // Messages can contain Apple's customer text; log the code only.
        logger.error("ipatool \(operation) failed: code=\(failure.code)")
        switch failure.code {
        case "authCodeRequired": throw IPAToolError.authCodeRequired
        case "passwordTokenExpired": throw IPAToolError.passwordTokenExpired
        case "licenseRequired": throw IPAToolError.licenseRequired
        case "canceled": throw IPAToolError.canceled
        default: throw IPAToolError.failed(code: failure.code, message: failure.message)
        }
    }

    private static func call(operation: String, body: Data) -> Data {
        #if ASSPP_IPATOOL
            let request = String(decoding: body, as: UTF8.self)
            guard let output = operation.withCString({ op in
                request.withCString { AssppIPAToolCall(UnsafeMutablePointer(mutating: op), UnsafeMutablePointer(mutating: $0)) }
            }) else {
                return Data(#"{"ok":false,"error":{"code":"internal","message":"no response"}}"#.utf8)
            }
            defer { AssppIPAToolFree(output) }
            return Data(String(cString: output).utf8)
        #else
            return Data(#"{"ok":false,"error":{"code":"unavailable","message":"unavailable"}}"#.utf8)
        #endif
    }

    private static func cancel(requestID: String) {
        #if ASSPP_IPATOOL
            requestID.withCString { AssppIPAToolCancel(UnsafeMutablePointer(mutating: $0)) }
        #endif
    }

    // MARK: - Diagnostics

    /// Moves the bridge's progress lines (operation timing, first-use download
    /// of Apple components) into the app log and the visible status. Swift
    /// initializes a static stored property exactly once, which starts one pump.
    private static let logPump: Void = {
        _ = Task.detached(priority: .utility) {
            while true {
                let lines = drainLog()
                if !lines.isEmpty {
                    for line in lines {
                        logger.info("[ipatool] \(line)")
                    }
                    let latest = lines.last
                    await MainActor.run { IPAToolStatus.shared.message = latest }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }()

    private static func startLogPump() {
        _ = logPump
    }

    private static func drainLog() -> [String] {
        #if ASSPP_IPATOOL
            guard let output = AssppIPAToolDrainLog() else { return [] }
            defer { AssppIPAToolFree(output) }
            return String(cString: output)
                .split(separator: "\n")
                .map(String.init)
        #else
            return []
        #endif
    }
}

/// Latest ipatool progress line, shown while a long first-time sign-in runs.
@Observable
@MainActor
final class IPAToolStatus {
    static let shared = IPAToolStatus()
    var message: String?
}
