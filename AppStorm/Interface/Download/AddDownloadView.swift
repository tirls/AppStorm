//
//  AddDownloadView.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/13.
//

import ApplePackage
import ButtonKit
import SwiftUI

struct AddDownloadView: View {
    @State private var selectedDownload: PackageManifest?
    @State private var bundleID: String = ""
    @State private var searchType: EntityType = .iPhone
    @State private var selection: AppStore.UserAccount.ID = .init()
    @State private var hint = ""

    @FocusState private var searchKeyFocused

    @State private var avm = AppStore.this
    @State private var dvm = Downloads.this

    @Environment(\.dismiss) private var dismiss

    var account: AppStore.UserAccount? {
        avm.accounts.first { $0.id == selection }
    }

    var body: some View {
        Form {
            Section {
                TextField("Bundle ID", text: $bundleID)
                #if os(iOS)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.none)
                #endif
                    .focused($searchKeyFocused)
                Picker("EntityType", selection: $searchType) {
                    ForEach(EntityType.allCases, id: \.self) { type in
                        Text(type.rawValue)
                            .tag(type)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Bundle ID")
            } footer: {
                Text("Tell us the bundle ID of the app to initiate a direct download. Useful to download apps that are no longer available in App Store.")
            }

            Section {
                Picker("Account", selection: $selection) {
                    ForEach(avm.accounts) { account in
                        Text(account.account.email)
                            .id(account.id)
                    }
                }
                .pickerStyle(.menu)
                .onAppear { selection = avm.accounts.first?.id ?? .init() }
                .redacted(reason: .placeholder, isEnabled: avm.demoMode)
            } header: {
                Text("Account")
            } footer: {
                Text("Select an account to download this app")
            }

            if let account, avm.needsSignIn(account) {
                SignInAgainSection(account: account)
            }

            Section {
                AsyncButton {
                    guard let account, let login = avm.login(for: account.id),
                          let region = ApplePackage.Configuration.countryCode(for: account.account.store) else { return }
                    let platform = searchType
                    let requestedID = bundleID
                    @MainActor func stillSelected() -> Bool {
                        avm.isCurrent(login) && selection == login.accountID
                            && searchType == platform && bundleID == requestedID
                    }
                    searchKeyFocused = false
                    hint = ""
                    do {
                        let software = try await ApplePackage.Lookup.lookup(
                            bundleID: requestedID, countryCode: region, entityType: platform
                        )
                        guard stillSelected() else { return }
                        let package = AppStore.AppPackage(software: software, entityType: platform)
                        let request = try await dvm.startDownload(
                            for: package, login: login, region: region, stillSelected: stillSelected
                        )
                        guard stillSelected() else { return }
                        selectedDownload = request
                    } catch is CancellationError {
                        return
                    } catch {
                        guard stillSelected() else { return }
                        hint = error.localizedDescription
                        throw error
                    }
                } label: {
                    Text("Request Download")
                }
                .disabledWhenLoading()
                .disabled(bundleID.isEmpty)
                .disabled(account == nil)
            } footer: {
                if hint.isEmpty {
                    Text("The package can be installed later from the Downloads page.")
                } else {
                    Text(hint)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Direct Download")
        .navigationDestination(item: $selectedDownload) { PackageView(pkg: $0) }
    }
}
