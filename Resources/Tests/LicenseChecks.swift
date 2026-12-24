import Foundation

// Match ApplePackage's public download error when building without SPM.
#if canImport(ApplePackage)
    import ApplePackage
#else
    enum ApplePackageError: Error {
        case licenseRequired
    }
#endif

@main
struct LicenseChecks {
    static func main() async throws {
        freeAppsOfferAcquisition()
        paidAppsRequirePurchase()
        unknownPriceRequiresVerification()
        await expiredLoginsRequireSignIn()
        try await alreadyOwnedAchievesTheLicenseGoal()
        try await rejectNonFreeAcquisition()
        try await otherErrorsRemainFailures()
        downloadDetailsKeepLicenseGuidance()
        try await confirmationRetriesOriginalBuild()
        try await changedSelectionInvalidatesConfirmation()
        try await changedTargetWhilePurchasingStopsRetry()
        try await expiredLoginCannotCommitLateSuccess()
        try await alreadyOwnedRetriesOnceAndStopsOnMissingLicense()
        try await promptsIdentifyAppAccountAndRetryPolicy()
        try await signingInAgainInvalidatesConfirmation()
        print("License checks passed")
    }

    private static let missing: [Error] = [
        IPAToolError.licenseRequired,
        ApplePackageError.licenseRequired,
        StoreDownloadError.rejected("9610", "License required"),
        purchaseError("license not found or app id is invalid (failureType: 9610)"),
    ]

    private static func freeAppsOfferAcquisition() {
        for error in missing {
            let issue = StoreIssue(error)
            precondition(issue.canAcquireLicense(price: 0))
            precondition(issue.message(price: 0) == "This account does not have a license for this app. Acquire a license first.")
            precondition(issue.stopsHistory)
        }
    }

    private static func paidAppsRequirePurchase() {
        for error in missing {
            let issue = StoreIssue(error)
            precondition(!issue.canAcquireLicense(price: 4.99))
            precondition(issue.message(price: 4.99) == "Only free apps can be licensed here. Buy paid apps in the App Store first.")
        }
    }

    private static func unknownPriceRequiresVerification() {
        for error in missing {
            let issue = StoreIssue(error)
            precondition(!issue.canAcquireLicense(price: nil))
            precondition(issue.message(price: nil) == "Check the app's price in the App Store before acquiring a license.")
        }
    }

    // ApplePackage ensureFailed(_:) wraps purchase failures in an NSError.
    private static func purchaseError(_ message: String) -> NSError {
        NSError(domain: "ensureFailed(_:)", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    @MainActor
    private static func expiredLoginsRequireSignIn() async {
        struct Account: Identifiable { let id = "account@example.test" }
        let errors: [Error] = [
            IPAToolError.passwordTokenExpired,
            purchaseError("password token is expired"),
            purchaseError("password token is expired (failureType: 2042)"),
            StoreDownloadError.rejected("2034", ""),
            StoreDownloadError.rejected("2042", "Your password has changed."),
        ]
        for error in errors {
            let account = Account()
            let sessions = AccountSessions(accounts: [account], isExpired: { StoreIssue($0) == .expiredSession })
            do {
                try await sessions.withAccount(login: sessions.login(for: account.id)!) { _ -> Void in
                    throw error
                } commit: { _, _ in
                    preconditionFailure("Rejected login should not succeed")
                }
            } catch {
                let issue = StoreIssue(error)
                precondition(sessions.expiredSessionIDs.contains(account.id))
                precondition(issue.stopsHistory && !issue.canAcquireLicense(price: 0))
                precondition(issue.message(price: 0) == "The account session expired. Sign in to this account again.")
            }
        }
    }

    private static func alreadyOwnedAchievesTheLicenseGoal() async throws {
        let errors: [Error] = [
            IPAToolError.failed(code: "licenseAlreadyExists", message: ""),
            purchaseError("app is already purchased (failureType: 5002)"),
        ]
        for error in errors {
            let result = try await LicenseResult.acquire(price: 0) { throw error }
            precondition(result == .alreadyOwned)
            precondition(result.message == "This account already owns a license for this app.")
            precondition(!StoreIssue(error).canAcquireLicense(price: 0))
        }
    }

    private static func rejectNonFreeAcquisition() async throws {
        for price: Double? in [nil, 4.99] {
            do {
                _ = try await LicenseResult.acquire(price: price) {
                    preconditionFailure("Only explicitly free apps may request a license")
                }
                preconditionFailure("No license should be granted")
            } catch {
                precondition(error.localizedDescription == (price == nil
                    ? "Check the app's price in the App Store before acquiring a license."
                    : "Only free apps can be licensed here. Buy paid apps in the App Store first."))
            }
        }
    }

    private static func otherErrorsRemainFailures() async throws {
        let errors: [Error] = [
            IPAToolError.failed(code: "failed", message: "network timeout"),
            purchaseError("app is already purchased, unavailable, or delisted (failureType: 2040)"),
            StoreDownloadError.rejected("5002", "Download unavailable"),
        ]
        for error in errors {
            do {
                _ = try await LicenseResult.acquire(price: 0) { throw error }
                preconditionFailure("An ambiguous response must not grant a license")
            } catch let failure {
                let issue = StoreIssue(failure)
                precondition(!issue.stopsHistory && !issue.canAcquireLicense(price: 0))
                precondition(issue.message(price: 0) == error.localizedDescription)
            }
        }
    }

    private static func downloadDetailsKeepLicenseGuidance() {
        for error in missing {
            let issue = StoreIssue(error)
            precondition(issue.downloadMessage(price: 0) == "This account does not have a license for this app. Acquire a license first.")
        }
        let unavailable = StoreIssue(StoreDownloadError.rejected("5002", "Download unavailable"))
        precondition(unavailable.downloadMessage(price: nil) == "Unable to retrieve download URL. Please try again later.\nDownload unavailable")
    }

    private struct Account: Identifiable {
        var id = "alice@example.test"
    }

    private static let build = DownloadTarget(
        accountID: "alice@example.test", region: "US", bundleID: "test.app",
        appID: 200, platform: "iPhone", version: "1.0", externalVersionID: "101"
    )

    @MainActor
    private static func confirmationRetriesOriginalBuild() async throws {
        for readOnly in [true, false] {
            let sessions = AccountSessions(accounts: [Account()])
            let login = sessions.login(for: build.accountID)!
            let request = LicenseRequest(login: login, target: build, price: 0)
            var licensed: DownloadTarget?
            var downloaded: DownloadTarget?
            try await request.confirm(in: sessions, readOnly: readOnly, selection: { request }) { account, target in
                precondition(account.id == build.accountID)
                licensed = target
            } retry: { retry in
                precondition(retry.login == login && retry.target == licensed)
                downloaded = retry.target
            }
            precondition(downloaded == build)
        }
    }

    @MainActor
    private static func changedSelectionInvalidatesConfirmation() async throws {
        let bob = Account(id: "bob@example.test")
        let sessions = AccountSessions(accounts: [Account(), bob])
        let login = sessions.login(for: build.accountID)!
        let request = LicenseRequest(login: login, target: build, price: 0)
        let changes: [(inout DownloadTarget) -> Void] = [
            { $0.accountID = bob.id }, { $0.region = "JP" }, { $0.bundleID = "other.app" },
            { $0.appID = 201 }, { $0.platform = "iPad" }, { $0.version = "2" }, { $0.externalVersionID = "102" },
        ]
        var selections: [LicenseRequest?] = changes.map { change in
            var target = build
            change(&target)
            return LicenseRequest(login: sessions.login(for: target.accountID)!, target: target, price: 0)
        }
        selections += [nil, LicenseRequest(login: login, target: build, price: nil),
                       LicenseRequest(login: login, target: build, price: 1.99)]
        try await sessions.signIn(email: bob.id) { bob }
        for selection in selections {
            do {
                try await request.confirm(in: sessions, readOnly: false, selection: { selection }) { _, _ in
                    preconditionFailure("An old prompt licensed the wrong selection")
                }
                preconditionFailure("Selection changed")
            } catch is CancellationError {}
        }
    }

    @MainActor
    private static func changedTargetWhilePurchasingStopsRetry() async throws {
        let sessions = AccountSessions(accounts: [Account()])
        let login = sessions.login(for: build.accountID)!
        let request = LicenseRequest(login: login, target: build, price: 0)
        for readOnly in [true, false] {
            var selection: LicenseRequest? = request
            do {
                try await request.confirm(in: sessions, readOnly: readOnly, selection: { selection }) { _, _ in
                    var next = build
                    next.externalVersionID = "102"
                    selection = LicenseRequest(login: login, target: next, price: 0)
                } retry: { _ in
                    preconditionFailure("A superseded update started a download")
                }
                preconditionFailure("Selection changed during purchase")
            } catch is CancellationError {}
        }
    }

    @MainActor
    private static func expiredLoginCannotCommitLateSuccess() async throws {
        for duringRetry in [false, true] {
            let sessions = AccountSessions(accounts: [Account()], isExpired: { StoreIssue($0) == .expiredSession })
            let login = sessions.login(for: build.accountID)!
            let request = LicenseRequest(login: login, target: build, price: 0)
            func expire() async {
                try? await sessions.withAccount(login: login, readOnly: true) { _ -> Void in
                    throw IPAToolError.passwordTokenExpired
                } commit: { _, _ in }
            }
            do {
                try await request.confirm(in: sessions, readOnly: true, selection: { request }) { _, _ in
                    if !duringRetry { await expire() }
                } retry: { retry in
                    precondition(duringRetry, "Retried an expired purchase")
                    try await sessions.withAccount(login: retry.login, readOnly: true) { _ in
                        await expire()
                    } commit: { _, _ in
                        preconditionFailure("Expired login created a download")
                    }
                }
                preconditionFailure("A concurrent rejection expired the login")
            } catch is CancellationError {}
            precondition(sessions.expiredSessionIDs.contains(login.accountID))
        }
    }

    @MainActor
    private static func alreadyOwnedRetriesOnceAndStopsOnMissingLicense() async throws {
        for readOnly in [true, false] {
            let sessions = AccountSessions(accounts: [Account()])
            let request = LicenseRequest(login: sessions.login(for: build.accountID)!, target: build, price: 0)
            var attempted = false
            do {
                try await request.confirm(in: sessions, readOnly: readOnly, selection: { request }) { _, _ in
                    if readOnly { throw IPAToolError.failed(code: "licenseAlreadyExists", message: "") }
                    throw purchaseError("app is already purchased (failureType: 5002)")
                } retry: { retry in
                    precondition(!attempted && retry == request)
                    attempted = true
                    if readOnly { throw IPAToolError.licenseRequired }
                    throw StoreDownloadError.rejected("9610", "License required")
                }
                preconditionFailure("Rejected retry must surface a failure")
            } catch {
                precondition(attempted && !StoreIssue(error).canAcquireLicense(price: 0))
                precondition(error.localizedDescription == "The App Store still requires a license. Try updating again later.")
            }
        }
    }

    @MainActor
    private static func promptsIdentifyAppAccountAndRetryPolicy() async throws {
        let sessions = AccountSessions(accounts: [Account()])
        let request = LicenseRequest(login: sessions.login(for: build.accountID)!, target: build, price: 0)
        precondition(request.prompt(appName: "Photo", update: true) ==
            "Acquire a free license for Photo with alice@example.test?\nApp Storm will retry this update once.")
        let result = try await request.confirm(in: sessions, readOnly: true, selection: { request }) { _, _ in }
        precondition(result == .acquired && request.prompt(appName: "Photo", update: false) ==
            "Acquire a free license for Photo with alice@example.test?\nRequest the download again to continue.")
    }

    @MainActor
    private static func signingInAgainInvalidatesConfirmation() async throws {
        for readOnly in [true, false] {
            for error in [nil, IPAToolError.passwordTokenExpired] {
                let sessions = AccountSessions(accounts: [Account()], isExpired: { StoreIssue($0) == .expiredSession })
                let request = LicenseRequest(login: sessions.login(for: build.accountID)!, target: build, price: 0)
                do {
                    try await request.confirm(in: sessions, readOnly: readOnly, selection: { request }) { _, _ in
                        try await sessions.signIn(email: build.accountID) { Account() }
                        if let error { throw error }
                    } retry: { _ in
                        preconditionFailure("A previous login started a download")
                    }
                    preconditionFailure("A previous login reported success")
                } catch is CancellationError {}
                precondition(sessions.expiredSessionIDs.isEmpty && !sessions.isCurrent(request.login))
            }
        }
    }
}
