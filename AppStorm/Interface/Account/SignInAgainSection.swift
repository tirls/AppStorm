//
//  SignInAgainSection.swift
//  AppStorm
//
//  App Storm keeps no password, so an account whose session expired (or that
//  an earlier version saved without an ipatool session) is renewed by the user
//  signing in again. These views put that step where a Store request needs it.
//

import SwiftUI

struct SignInAgainSection: View {
    let account: AppStore.UserAccount

    @State private var isSigningIn = false

    var body: some View {
        Section {
            Label("This account needs to sign in again.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Button("Sign In Again") { isSigningIn = true }
        } footer: {
            Text("The account's session has expired or was saved by an earlier version. App Storm does not save passwords, so enter the password to continue.")
        }
        .sheet(isPresented: $isSigningIn) {
            SignInAgainSheet(email: account.account.email)
        }
    }
}

struct SignInAgainSheet: View {
    let email: String

    var body: some View {
        #if os(macOS)
            AddAccountView(email: email)
                .frame(minWidth: 480, idealWidth: 520, minHeight: 340, idealHeight: 380)
        #else
            NavigationStack {
                AddAccountView(email: email)
            }
        #endif
    }
}
