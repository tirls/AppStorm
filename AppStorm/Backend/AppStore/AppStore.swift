//
//  AppStore.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import Foundation

@Observable
@MainActor
class AppStore {
    let sessions: AccountSessions<UserAccount>

    var accounts: [UserAccount] { sessions.accounts }

    func login(for id: String) -> AccountLogin? {
        sessions.login(for: id)
    }

    func isCurrent(_ login: AccountLogin) -> Bool {
        sessions.isCurrent(login)
    }

    @ObservationIgnored
    private var _deviceIdentifier = Persist<String>(
        key: "DeviceIdentifier",
        defaultValue: "",
        engine: KeychainStorage(service: "io.github.tirls.AppStorm.DeviceIdentifier"),
    )

    var deviceIdentifier: String {
        get {
            access(keyPath: \.deviceIdentifier)
            return _deviceIdentifier.wrappedValue
        }
        set {
            withMutation(keyPath: \.deviceIdentifier) {
                _deviceIdentifier.wrappedValue = newValue
            }
            ApplePackage.Configuration.deviceIdentifier = newValue
            IPATool.configure(deviceIdentifier: newValue)
        }
    }

    @ObservationIgnored
    private var _demoMode = Persist<Bool>(key: "DemoMode", defaultValue: false)

    var demoMode: Bool {
        get {
            access(keyPath: \.demoMode)
            return _demoMode.wrappedValue
        }
        set {
            withMutation(keyPath: \.demoMode) {
                _demoMode.wrappedValue = newValue
            }
        }
    }

    static let this = AppStore()

    /// True when Store requests for this account fail until the user signs in
    /// again: Apple rejected its session, or an earlier version saved the
    /// account without an ipatool session.
    func needsSignIn(_ account: UserAccount) -> Bool {
        sessions.expiredSessionIDs.contains(account.id) || (IPATool.isAvailable && account.ipatool == nil)
    }

    static func normalizedDeviceIdentifier(_ value: String) -> String? {
        let identifier = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .uppercased()
        guard identifier.utf8.count == 12,
              identifier.utf8.allSatisfy({ (48 ... 57).contains($0) || (65 ... 70).contains($0) }),
              !["020000000000", "000000000000", "FFFFFFFFFFFF"].contains(identifier)
        else { return nil }
        return identifier
    }

    private init() {
        var storage = Persist<[UserAccount]>(
            key: "Accounts",
            defaultValue: [],
            engine: KeychainStorage(service: "io.github.tirls.AppStorm.Accounts"),
        )
        // Earlier versions saved each account's password for automatic
        // re-authentication. Drop it; sessions keep working until they expire.
        if storage.wrappedValue.contains(where: \.containsPassword) {
            storage.wrappedValue = storage.wrappedValue.map { $0.removingPassword() }
            logger.info("removed saved passwords from stored accounts")
        }
        sessions = AccountSessions(
            accounts: storage.wrappedValue,
            isExpired: { StoreIssue($0) == .expiredSession },
            saveChanges: { storage.wrappedValue = $0 },
            saveSignIn: {
                do {
                    try storage.setAndSave($0)
                } catch {
                    throw AccountStorageError()
                }
            },
        )

        // Preserve identifiers used by existing accounts until the user edits them.
        if deviceIdentifier.isEmpty || (accounts.isEmpty && Self.normalizedDeviceIdentifier(deviceIdentifier) == nil) {
            if let systemIdentifier = (try? ApplePackage.DeviceIdentifier.system()).flatMap(Self.normalizedDeviceIdentifier) {
                deviceIdentifier = systemIdentifier
                logger.info("obtained system device identifier")
            } else {
                logger.info("using a generated device identifier")
                var randomIdentifier = ApplePackage.DeviceIdentifier.random()
                while Self.normalizedDeviceIdentifier(randomIdentifier) == nil {
                    randomIdentifier = ApplePackage.DeviceIdentifier.random()
                }
                deviceIdentifier = randomIdentifier
            }
        }
        ApplePackage.Configuration.deviceIdentifier = deviceIdentifier
        IPATool.configure(deviceIdentifier: deviceIdentifier)
    }

    private struct AccountStorageError: LocalizedError {
        var errorDescription: String? {
            String(localized: "Unable to save the account to Keychain. Check the app's code signing and Keychain access, then try again.")
        }
    }

    func delete(id: UserAccount.ID) {
        logger.info("deleting account id: \(id)")
        sessions.delete(id: id)
        IPATool.forget(email: id)
    }

    var possibleRegions: Set<String> {
        Set(accounts.compactMap { ApplePackage.Configuration.countryCode(for: $0.account.store) })
    }

    func eligibleAccounts(for region: String) -> [UserAccount] {
        accounts.filter { ApplePackage.Configuration.countryCode(for: $0.account.store) == region }
    }

    func licenseRequest(for account: UserAccount, package: AppPackage) -> LicenseRequest? {
        guard let login = login(for: account.id) else { return nil }
        return LicenseRequest(
            login: login, target: DownloadTarget(package: package, account: account),
            price: package.software.price
        )
    }

    @discardableResult
    func acquireLicense(
        _ request: LicenseRequest, package: AppPackage,
        selection: @MainActor () -> LicenseRequest?,
        retry: (@MainActor (LicenseRequest) async throws -> Void)? = nil
    ) async throws -> LicenseResult {
        try await request.confirm(
            in: sessions, readOnly: IPATool.isAvailable, selection: selection,
            purchase: { account, target in
                guard !self.needsSignIn(account), DownloadTarget(package: package, account: account) == target,
                      package.software.price == request.price else { throw CancellationError() }
                if IPATool.isAvailable {
                    try await IPATool.purchase(account: account.requireIPAToolAccount(), package: package)
                } else {
                    try await ApplePackage.Purchase.purchase(account: &account.account, app: package.software)
                }
            },
            retry: retry
        )
    }

    func withAccount<T, U>(
        login: AccountLogin,
        _ request: @MainActor (inout UserAccount) async throws -> T,
        commit: @MainActor (UserAccount, T) throws -> U
    ) async throws -> U {
        try await sessions.withAccount(login: login, readOnly: IPATool.isAvailable, request, commit: commit)
    }
}
