//
//  AccountSessions.swift
//  AppStorm
//

import Foundation
import Observation

struct AccountLogin: Hashable, Sendable {
    let accountID: String
    private let generation = UUID()
}

@MainActor
@Observable
final class AccountSessions<Account: Identifiable> where Account.ID == String {
    private(set) var accounts: [Account]

    private var logins: [String: AccountLogin] = [:]

    private(set) var expiredSessionIDs: Set<String> = []
    private let isExpired: (Error) -> Bool

    private let saveChanges: ([Account]) -> Void
    private let saveSignIn: ([Account]) throws -> Void

    init(
        accounts: [Account],
        isExpired: @escaping (Error) -> Bool = { _ in false },
        saveChanges: @escaping ([Account]) -> Void = { _ in },
        saveSignIn: @escaping ([Account]) throws -> Void = { _ in }
    ) {
        self.saveChanges = saveChanges
        self.saveSignIn = saveSignIn
        self.isExpired = isExpired
        self.accounts = accounts
        for account in accounts { logins[account.id] = AccountLogin(accountID: account.id) }
    }

    func login(for id: String) -> AccountLogin? {
        logins[id]
    }

    func isCurrent(_ login: AccountLogin) -> Bool {
        logins[login.accountID] == login
    }

    @discardableResult
    func signIn(email: String, _ authenticate: @MainActor () async throws -> Account) async throws -> Account {
        // The Store may return a canonical email different from the input.
        try Task.checkCancellation()
        let previous = logins
        let account: Account
        do {
            account = try await authenticate()
        } catch {
            try Task.checkCancellation()
            guard previous[email] == logins[email] else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard previous[email] == logins[email], previous[account.id] == logins[account.id] else {
            throw CancellationError()
        }
        let updated = (accounts.filter { $0.id != email && $0.id != account.id } + [account])
            .sorted { $0.id < $1.id }
        try saveSignIn(updated)
        accounts = updated
        expiredSessionIDs.remove(email)
        expiredSessionIDs.remove(account.id)
        logins.removeValue(forKey: email)
        logins[account.id] = AccountLogin(accountID: account.id)
        return account
    }

    func delete(id: String) {
        accounts.removeAll { $0.id == id }
        saveChanges(accounts)
        logins.removeValue(forKey: id)
        expiredSessionIDs.remove(id)
    }

    // ApplePackage mutates its account argument. Start each such request with
    // the previous one's committed cookies, without blocking other logins.
    @ObservationIgnored
    private var waiting: [AccountLogin: [CheckedContinuation<Void, Never>]] = [:]

    private func acquire(_ login: AccountLogin) async {
        if waiting[login] == nil {
            waiting[login] = []
        } else {
            await withCheckedContinuation { waiting[login]?.append($0) }
        }
    }

    private func release(_ login: AccountLogin) {
        if waiting[login]?.isEmpty == false {
            waiting[login]?.removeFirst().resume()
        } else {
            waiting.removeValue(forKey: login)
        }
    }

    func withAccount<T, U>(
        login: AccountLogin,
        readOnly: Bool = false,
        _ request: @MainActor (inout Account) async throws -> T,
        commit: @MainActor (Account, T) throws -> U
    ) async throws -> U {
        if !readOnly { await acquire(login) }
        defer { if !readOnly { release(login) } }
        try Task.checkCancellation()
        guard isCurrent(login), !expiredSessionIDs.contains(login.accountID),
              var account = accounts.first(where: { $0.id == login.accountID }) else { throw CancellationError() }
        let result: T
        do {
            result = try await request(&account)
        } catch {
            try Task.checkCancellation()
            guard isCurrent(login) else { throw CancellationError() }
            if isExpired(error) { expiredSessionIDs.insert(login.accountID) }
            throw error
        }
        // Canceling local handling cannot undo an accepted Store purchase.
        try Task.checkCancellation()
        guard isCurrent(login), !expiredSessionIDs.contains(login.accountID),
              let index = accounts.firstIndex(where: { $0.id == login.accountID }) else { throw CancellationError() }
        if !readOnly {
            accounts[index] = account
            saveChanges(accounts)
        }
        return try commit(accounts[index], result)
    }
}
