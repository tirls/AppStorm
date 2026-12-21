import Foundation

struct LicenseRequest: Equatable {
    let login: AccountLogin
    let target: DownloadTarget
    let price: Double?

    func prompt(appName: String, update: Bool, hideAccount: Bool = false) -> String {
        let email = hideAccount ? "••••••" : target.accountID
        let question = String(localized: "Acquire a free license for \(appName) with \(email)?")
        let next = update
            ? String(localized: "App Storm will retry this update once.")
            : String(localized: "Request the download again to continue.")
        return question + "\n" + next
    }

    @MainActor
    @discardableResult
    func confirm<Account>(
        in sessions: AccountSessions<Account>, readOnly: Bool,
        selection: @MainActor () -> LicenseRequest?,
        purchase: @MainActor (inout Account, DownloadTarget) async throws -> Void,
        retry: (@MainActor (LicenseRequest) async throws -> Void)? = nil
    ) async throws -> LicenseResult {
        let result = try await sessions.withAccount(login: login, readOnly: readOnly) { account in
            guard selection() == self, account.id == target.accountID else { throw CancellationError() }
            return try await LicenseResult.acquire(price: price) {
                try await purchase(&account, target)
            }
        } commit: { _, result in result }
        guard selection() == self, sessions.isCurrent(login) else { throw CancellationError() }
        do {
            try await retry?(self)
        } catch where StoreIssue(error) == .licenseRequired {
            throw RetryFailure()
        }
        return result
    }

    private struct RetryFailure: LocalizedError {
        var errorDescription: String? {
            String(localized: "The App Store still requires a license. Try updating again later.")
        }
    }
}
