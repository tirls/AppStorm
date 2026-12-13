//
//  UserAccount.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import Foundation

extension AppStore {
    struct UserAccount: Codable, Identifiable, Hashable, Equatable, Sendable {
        var id: String {
            account.email
        }

        var account: ApplePackage.Account
        /// Session from the ipatool Store engine. Optional so accounts saved by
        /// earlier versions still decode; they sign in again before downloading.
        var ipatool: IPAToolAccount?

        init(account: ApplePackage.Account, ipatool: IPAToolAccount? = nil) {
            self.account = account
            self.ipatool = ipatool
        }

        static func == (lhs: UserAccount, rhs: UserAccount) -> Bool {
            lhs.id == rhs.id
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }

        /// App Storm keeps the session Apple issues at sign-in, never the
        /// password: when the session expires the user signs in again.
        var containsPassword: Bool {
            !account.password.isEmpty || !(ipatool?.password ?? "").isEmpty
        }

        func removingPassword() -> UserAccount {
            var copy = self
            copy.account.password = ""
            copy.ipatool?.password = nil
            return copy
        }

        /// What a download record keeps about its account: enough to show the
        /// email and region, with no password, token, cookie or Store session.
        func removingCredentials() -> UserAccount {
            var copy = removingPassword()
            copy.account.passwordToken = ""
            copy.account.cookie = []
            copy.ipatool = nil
            return copy
        }
    }
}
