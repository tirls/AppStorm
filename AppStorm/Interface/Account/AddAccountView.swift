//
//  AddAccountView.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import ButtonKit
import SwiftUI

struct AddAccountView: View {
    @State private var vm = AppStore.this
    @Environment(\.dismiss) private var dismiss

    /// Set when signing in again to a saved account; the email is then fixed.
    private let existingEmail: String?

    @State private var email: String
    @State private var password: String = ""
    @State private var isPasswordHidden = true

    @State private var codeRequired: Bool = false
    @State private var code: String = ""

    @State private var authenticator: ApplePackage.Authenticator?
    @State private var isAuthenticating = false
    @State private var error: Error?
    @State private var components = AppleComponents.shared

    init(email existingEmail: String? = nil) {
        self.existingEmail = existingEmail
        _email = State(initialValue: existingEmail ?? "")
    }

    var body: some View {
        Form {
            Section {
                TextField("Email (Apple ID)", text: $email)
                #if os(iOS)
                    .disableAutocorrection(true)
                    .autocapitalization(.none)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                #endif
                    .disabled(existingEmail != nil)
                if isPasswordHidden {
                    SecureField("Password", text: $password)
                    #if os(iOS)
                        .textContentType(.password)
                    #endif
                } else {
                    TextField(text: $password) {
                        Text("Password")
                            .font(.body)
                    }
                    #if os(iOS)
                    .disableAutocorrection(true)
                    .autocapitalization(.none)
                    .textContentType(.password)
                    #endif
                    .font(.body.monospaced())
                }
            } header: {
                HStack {
                    Text("Apple ID")
                    Spacer()
                    Button(isPasswordHidden ? "Show Password" : "Hide Password") {
                        isPasswordHidden.toggle()
                    }
                    .disabled(password.isEmpty)
                }
            } footer: {
                if existingEmail == nil {
                    Text("Your password is used only to sign in and is not saved. The session Apple returns is kept in this device's Keychain and is not synced to iCloud.")
                } else {
                    Text("Sign in again to renew this account's session. App Storm does not save your password; it is used only for this sign-in.")
                }
            }
            if codeRequired {
                Section {
                    TextField("2FA Code (Optional)", text: $code)
                    #if os(iOS)
                        .disableAutocorrection(true)
                        .autocapitalization(.none)
                        .keyboardType(.numberPad)
                    #endif
                } header: {
                    Text("2FA Code")
                } footer: {
                    Text("Although the 2FA code is marked as optional, it's because we don't know if you have it enabled or just entered an incorrect password. Provide it if you have 2FA enabled.\n\nhttps://support.apple.com/102606")
                }
                .transition(.opacity)
            }
            Section {
                AsyncButton {
                    isAuthenticating = true
                    IPAToolStatus.shared.message = nil
                    #if os(iOS)
                        // The first ipatool sign-in downloads Apple components for
                        // a long time; auto-lock would suspend it.
                        UIApplication.shared.isIdleTimerDisabled = true
                    #endif
                    defer {
                        isAuthenticating = false
                        #if os(iOS)
                            UIApplication.shared.isIdleTimerDisabled = false
                        #endif
                    }
                    do {
                        // ipatool keeps its own per-account session across code attempts.
                        var session: ApplePackage.Authenticator?
                        if !IPATool.isAvailable {
                            if let authenticator {
                                session = authenticator
                            } else {
                                session = try await ApplePackage.Authenticator()
                                authenticator = session
                            }
                        }
                        _ = try await vm.authenticate(email: email, password: password, code: code, using: session)
                        logger.info("authentication successful for user")
                        dismiss()
                    } catch is CancellationError {
                        return
                    } catch {
                        logger.error("authentication failed: \(error.localizedDescription)")
                        self.error = error
                        if case ApplePackage.AuthenticationError.verificationCodeRequired = error {
                            codeRequired = true
                        }
                        if error as? IPAToolError == .authCodeRequired {
                            codeRequired = true
                        }
                        throw error
                    }
                } label: {
                    Text("Authenticate")
                }
                .disabledWhenLoading()
                .disabled(email.isEmpty || password.isEmpty)
            } footer: {
                if isAuthenticating, IPATool.isAvailable {
                    VStack(alignment: .leading, spacing: 4) {
                        if components.isDownloading, let status = components.status {
                            Text("Downloading the Apple components needed for the first sign-in. Keep App Storm open.")
                            AppleComponentsProgress(status: status, bytesPerSecond: components.bytesPerSecond)
                        } else if components.status?.cached != true {
                            Text("The first sign-in downloads several hundred MB of Apple components and can take a long time. Keep App Storm open.")
                        } else {
                            Text("Signing in…")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.secondary)
                    .onAppear { components.beginObserving() }
                    .onDisappear { components.endObserving() }
                } else if let error {
                    Text(error.localizedDescription)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .transition(.opacity)
                }
            }
        }
        .disabled(isAuthenticating)
        .formStyle(.grouped)
        .animation(.spring, value: codeRequired)
        .onChange(of: email) { resetAuthentication() }
        .onChange(of: password) { resetAuthentication() }
        #if os(iOS)
            .listStyle(.insetGrouped)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .navigationTitle(existingEmail == nil ? String(localized: "Add Account") : String(localized: "Sign In Again"))
    }

    private func resetAuthentication() {
        authenticator = nil
        codeRequired = false
        code = ""
        error = nil
    }
}
