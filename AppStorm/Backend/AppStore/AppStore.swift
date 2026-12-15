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
    @ObservationIgnored
    private var _accounts = Persist<[UserAccount]>(
        key: "Accounts",
        defaultValue: [],
        engine: KeychainStorage(service: "io.github.tirls.AppStorm.Accounts"),
    )

    var accounts: [UserAccount] {
        get {
            access(keyPath: \.accounts)
            return _accounts.wrappedValue
        }
        set {
            withMutation(keyPath: \.accounts) {
                _accounts.wrappedValue = newValue
            }
        }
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

    /// Accounts whose session Apple rejected during this run. App Storm keeps
    /// no password to renew a session, so the UI offers to sign in again.
    private(set) var expiredSessionIDs: Set<UserAccount.ID> = []

    /// True when Store requests for this account fail until the user signs in
    /// again: Apple rejected its session, or an earlier version saved the
    /// account without an ipatool session.
    func needsSignIn(_ account: UserAccount) -> Bool {
        expiredSessionIDs.contains(account.id) || (IPATool.isAvailable && account.ipatool == nil)
    }

    func noteFailure(_ error: Error, accountID: UserAccount.ID) {
        guard error.isExpiredSession else { return }
        expiredSessionIDs.insert(accountID)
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

        // Earlier versions saved each account's password for automatic
        // re-authentication. Drop it; sessions keep working until they expire.
        if accounts.contains(where: \.containsPassword) {
            accounts = accounts.map { $0.removingPassword() }
            logger.info("removed saved passwords from stored accounts")
        }
    }

    @discardableResult
    func save(email: String, account: ApplePackage.Account, ipatool: IPAToolAccount? = nil) throws -> UserAccount {
        logger.info("saving account for user")
        let account = UserAccount(account: account, ipatool: ipatool).removingPassword()
        let updatedAccounts = (accounts.filter { $0.account.email != email } + [account])
            .sorted { $0.account.email < $1.account.email }
        do {
            try withMutation(keyPath: \.accounts) {
                try _accounts.setAndSave(updatedAccounts)
            }
        } catch {
            throw AccountStorageError()
        }
        expiredSessionIDs.remove(account.id)
        return account
    }

    private struct AccountStorageError: LocalizedError {
        var errorDescription: String? {
            String(localized: "Unable to save the account to Keychain. Check the app's code signing and Keychain access, then try again.")
        }
    }

    func delete(id: UserAccount.ID) {
        logger.info("deleting account id: \(id)")
        accounts = accounts.filter { $0.id != id }
        expiredSessionIDs.remove(id)
        IPATool.forget(email: id)
    }

    var possibleRegions: Set<String> {
        Set(accounts.compactMap { ApplePackage.Configuration.countryCode(for: $0.account.store) })
    }

    func eligibleAccounts(for region: String) -> [UserAccount] {
        accounts.filter { ApplePackage.Configuration.countryCode(for: $0.account.store) == region }
    }

    enum LicenseResult {
        case acquired
        case alreadyOwned
    }

    /// Acquires a free app's license for the account.
    func acquireLicense(accountID: UserAccount.ID, package: AppPackage) async throws -> LicenseResult {
        do {
            if IPATool.isAvailable {
                guard let account = accounts.first(where: { $0.id == accountID }) else {
                    throw AuthenticationError.accountNotFound
                }
                do {
                    try await IPATool.purchase(account: account.requireIPAToolAccount(), package: package)
                } catch let error as IPAToolError where error.code == "licenseAlreadyExists" {
                    // Owning the license already is the outcome the user asked for.
                    return .alreadyOwned
                }
            } else {
                try await withAccount(id: accountID) { userAccount in
                    try await ApplePackage.Purchase.purchase(
                        account: &userAccount.account,
                        app: package.software,
                    )
                }
            }
        } catch {
            noteFailure(error, accountID: accountID)
            throw error
        }
        return .acquired
    }

    nonisolated func withAccount<T>(id: String, _ body: (inout UserAccount) async throws -> T) async throws -> T {
        guard var account = await accounts.first(where: { $0.id == id }) else {
            throw AuthenticationError.accountNotFound
        }
        let result: T
        do {
            result = try await body(&account)
        } catch {
            await noteFailure(error, accountID: id)
            throw error
        }
        let updatedAccount = account
        // Re-resolve by id: the accounts array may have been mutated (added,
        // removed, re-sorted) during the await, so the original index is stale.
        await MainActor.run {
            if let idx = accounts.firstIndex(where: { $0.id == id }) {
                accounts[idx] = updatedAccount
            }
        }
        return result
    }
}
