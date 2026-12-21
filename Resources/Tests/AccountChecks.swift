//
//  AccountChecks.swift
//  AppStorm
//

import Foundation

private struct Rejected: Error {}

private struct Account: Identifiable {
    let id: String
    var cookies: [String] = []
}

@main
@MainActor
struct AccountChecks {
    private static let alice = Account(id: "alice@example.test")

    static func main() async throws {
        try await currentLoginCanDownload()
        try await reloginDiscardsOldDownload()
        try await currentRejectionRequiresSignIn()
        try await reloginDiscardsOldRejection()
        try await deletingAccountInvalidatesPendingHistory()
        try await deletedAccountStaysDeletedDuringSignIn()
        try await failedSignInPreservesCurrentLogin()
        try await concurrentRequestsKeepChangesAndOtherAccountsProgress()
        try await readOnlyResultCannotReplaceUpdatedCookies()
        try await accountUpdatesAndRemovalSurviveRestart()
        try await canceledPurchaseCannotReportSuccess()
        try await canceledPurchaseDoesNotStartAfterWaiting()
        try await canceledSignInPreservesCurrentLogin()
        try await canceledFailureCannotExpireLogin()
        print("Account checks passed")
    }

    private static func currentLoginCanDownload() async throws {
        let sessions = AccountSessions(accounts: [alice])
        let login = sessions.login(for: alice.id)!
        var downloads: [String] = []
        try await sessions.withAccount(login: login) { account in
            account.cookies.append("updated")
            return "app.ipa"
        } commit: { _, file in
            downloads.append(file)
        }
        precondition(downloads == ["app.ipa"] && sessions.accounts.first?.cookies == ["updated"])
    }

    private static func reloginDiscardsOldDownload() async throws {
        let sessions = AccountSessions(accounts: [alice])
        let login = sessions.login(for: alice.id)!
        var downloads: [String] = []
        let response = Reply<String>()
        let pending = Task {
            try await sessions.withAccount(login: login) { account in
                account.cookies.append("old")
                return try await response.wait()
            } commit: { _, file in
                downloads.append(file)
            }
        }
        await response.untilRequested()
        try await sessions.signIn(email: alice.id) { Account(id: alice.id, cookies: ["new"]) }
        response.send(.success("old.ipa"))
        do {
            try await pending.value
            preconditionFailure("Previous login returned a download")
        } catch is CancellationError {}
        precondition(downloads.isEmpty && sessions.accounts.first?.cookies == ["new"])
    }

    private static func currentRejectionRequiresSignIn() async throws {
        let sessions = AccountSessions(accounts: [alice], isExpired: { $0 is Rejected })
        let login = sessions.login(for: alice.id)!
        do {
            try await sessions.withAccount(login: login) { _ -> Void in
                throw Rejected()
            } commit: { _, _ in
                preconditionFailure("Rejected request succeeded")
            }
        } catch is Rejected {}
        precondition(sessions.expiredSessionIDs.contains(alice.id))
        try await sessions.signIn(email: alice.id) { alice }
        precondition(sessions.expiredSessionIDs.isEmpty)
    }

    private static func reloginDiscardsOldRejection() async throws {
        let sessions = AccountSessions(accounts: [alice], isExpired: { $0 is Rejected })
        let login = sessions.login(for: alice.id)!
        var prompts: [String] = []
        let response = Reply<String>()
        let pending = Task {
            do {
                try await sessions.withAccount(login: login) { _ in
                    try await response.wait()
                } commit: { _, outcome in
                    prompts.append(outcome)
                }
            } catch is CancellationError {
                return
            } catch {
                prompts.append("Sign in")
            }
        }
        await response.untilRequested()
        try await sessions.signIn(email: alice.id) { alice }
        response.send(.failure(Rejected()))
        await pending.value
        precondition(prompts.isEmpty && sessions.expiredSessionIDs.isEmpty)
    }

    private static func deletingAccountInvalidatesPendingHistory() async throws {
        for addAgain in [false, true] {
            for result in [Result<[String], Error>.success(["1.0"]), .failure(Rejected())] {
                let sessions = AccountSessions(accounts: [alice], isExpired: { $0 is Rejected })
                let login = sessions.login(for: alice.id)!
                var history: [String] = []
                let response = Reply<[String]>()
                let pending = Task {
                    try await sessions.withAccount(login: login) { _ in
                        try await response.wait()
                    } commit: { _, versions in
                        history = versions
                    }
                }
                await response.untilRequested()
                sessions.delete(id: alice.id)
                if addAgain { try await sessions.signIn(email: alice.id) { alice } }
                response.send(result)
                do {
                    try await pending.value
                    preconditionFailure("Deleted login returned history")
                } catch is CancellationError {}
                precondition(history.isEmpty && sessions.expiredSessionIDs.isEmpty)
                precondition(sessions.accounts.map(\.id) == (addAgain ? [alice.id] : []))
            }
        }
    }

    private static func deletedAccountStaysDeletedDuringSignIn() async throws {
        let sessions = AccountSessions(accounts: [alice])
        let response = Reply<Account>()
        let pending = Task {
            try await sessions.signIn(email: alice.id) { try await response.wait() }
        }
        await response.untilRequested()
        sessions.delete(id: alice.id)
        response.send(.success(alice))
        do {
            _ = try await pending.value
            preconditionFailure("Old sign-in restored a deleted account")
        } catch is CancellationError {}
        precondition(sessions.accounts.isEmpty)
    }

    private static func failedSignInPreservesCurrentLogin() async throws {
        let sessions = AccountSessions(accounts: [alice], saveSignIn: { _ in throw Rejected() })
        let login = sessions.login(for: alice.id)!
        do {
            try await sessions.signIn(email: alice.id) { throw Rejected() }
            preconditionFailure("Sign-in should have failed")
        } catch is Rejected {}
        do {
            try await sessions.signIn(email: alice.id) { Account(id: alice.id, cookies: ["unsaved"]) }
            preconditionFailure("Sign-in without storage should have failed")
        } catch is Rejected {}
        precondition(sessions.isCurrent(login) && sessions.accounts.first?.cookies == [])
    }

    private static func concurrentRequestsKeepChangesAndOtherAccountsProgress() async throws {
        let bob = Account(id: "bob@example.test")
        let sessions = AccountSessions(accounts: [alice, bob])
        let login = sessions.login(for: alice.id)!
        let response = Reply<String>()
        let first = Task {
            try await sessions.withAccount(login: login) { account in
                account.cookies.append(try await response.wait())
            } commit: { _, _ in }
        }
        await response.untilRequested()
        let started = AsyncStream<Void>.makeStream()
        let second = Task {
            started.continuation.finish()
            try await sessions.withAccount(login: login) { account in
                account.cookies.append("second")
            } commit: { _, _ in }
        }
        for await _ in started.stream {}
        try await sessions.withAccount(login: sessions.login(for: bob.id)!) { account in
            account.cookies.append("independent")
        } commit: { _, _ in }
        response.send(.success("first"))
        try await first.value
        try await second.value
        precondition(sessions.accounts.map(\.cookies) == [["first", "second"], ["independent"]])
    }

    private static func readOnlyResultCannotReplaceUpdatedCookies() async throws {
        let sessions = AccountSessions(accounts: [alice])
        let login = sessions.login(for: alice.id)!
        let response = Reply<[String]>()
        let pending = Task {
            try await sessions.withAccount(login: login, readOnly: true) { _ in
                try await response.wait()
            } commit: { _, versions in
                versions
            }
        }
        await response.untilRequested()
        try await sessions.withAccount(login: login) { account in
            account.cookies.append("fresh")
        } commit: { _, _ in }
        response.send(.success(["1.0"]))
        let versions = try await pending.value
        precondition(versions == ["1.0"] && sessions.accounts.first?.cookies == ["fresh"])
    }

    private static func accountUpdatesAndRemovalSurviveRestart() async throws {
        var saved = [alice]
        let sessions = AccountSessions(accounts: saved, saveChanges: { saved = $0 })
        let login = sessions.login(for: alice.id)!
        try await sessions.withAccount(login: login) { account in
            account.cookies.append("saved")
        } commit: { _, _ in }
        let restored = AccountSessions(accounts: saved, saveChanges: { saved = $0 })
        precondition(restored.accounts.first?.cookies == ["saved"])
        restored.delete(id: alice.id)
        precondition(AccountSessions(accounts: saved).accounts.isEmpty)
    }

    private static func canceledPurchaseCannotReportSuccess() async throws {
        let sessions = AccountSessions(accounts: [alice])
        let login = sessions.login(for: alice.id)!
        let response = Reply<String>()
        var hints: [String] = []
        let pending = Task {
            try await sessions.withAccount(login: login, readOnly: true) { _ in
                try await response.wait()
            } commit: { _, outcome in
                hints.append(outcome)
            }
        }
        await response.untilRequested()
        pending.cancel()
        response.send(.success("Purchased"))
        do {
            try await pending.value
            preconditionFailure("Canceled purchase reached the UI")
        } catch is CancellationError {}
        precondition(hints.isEmpty)
    }

    private static func canceledPurchaseDoesNotStartAfterWaiting() async throws {
        let sessions = AccountSessions(accounts: [alice])
        let login = sessions.login(for: alice.id)!
        let response = Reply<String>()
        let first = Task {
            try await sessions.withAccount(login: login) { _ in
                try await response.wait()
            } commit: { _, _ in }
        }
        await response.untilRequested()
        let started = AsyncStream<Void>.makeStream()
        let second = Task {
            started.continuation.finish()
            try await sessions.withAccount(login: login) { _ -> Void in
                preconditionFailure("Canceled purchase sent to Store")
            } commit: { _, _ in }
        }
        for await _ in started.stream {}
        second.cancel()
        response.send(.success("ok"))
        try await first.value
        do {
            try await second.value
            preconditionFailure("Canceled purchase unexpectedly succeeded")
        } catch is CancellationError {}
    }

    private static func canceledSignInPreservesCurrentLogin() async throws {
        let sessions = AccountSessions(accounts: [alice])
        let login = sessions.login(for: alice.id)!
        let response = Reply<Account>()
        let pending = Task {
            try await sessions.signIn(email: alice.id) { try await response.wait() }
        }
        await response.untilRequested()
        pending.cancel()
        response.send(.success(Account(id: alice.id, cookies: ["canceled"])))
        do {
            _ = try await pending.value
            preconditionFailure("Canceled sign-in replaced a login")
        } catch is CancellationError {}
        precondition(sessions.isCurrent(login) && sessions.accounts.first?.cookies == [])
    }

    private static func canceledFailureCannotExpireLogin() async throws {
        let sessions = AccountSessions(accounts: [alice], isExpired: { $0 is Rejected })
        let login = sessions.login(for: alice.id)!
        let response = Reply<String>()
        let pending = Task {
            try await sessions.withAccount(login: login) { _ in
                try await response.wait()
            } commit: { _, _ in }
        }
        await response.untilRequested()
        pending.cancel()
        response.send(.failure(Rejected()))
        do {
            try await pending.value
        } catch is CancellationError {}
        precondition(sessions.expiredSessionIDs.isEmpty)
    }
}

@MainActor
private final class Reply<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Error>?

    func wait() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func untilRequested() async {
        while continuation == nil { await Task.yield() }
    }

    func send(_ result: Result<Value, Error>) {
        continuation!.resume(with: result)
    }
}
