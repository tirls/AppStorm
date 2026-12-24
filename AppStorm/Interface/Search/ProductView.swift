//
//  ProductView.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import ButtonKit
import Kingfisher
import SwiftUI

struct ProductView: View {
    @State private var archive: AppPackageArchive
    @Binding var navigationPath: NavigationPath

    var region: String {
        archive.region
    }

    init(archive: AppStore.AppPackage, region: String, navigationPath: Binding<NavigationPath>) {
        _archive = State(initialValue: AppPackageArchive(accountID: nil, region: region, package: archive))
        _navigationPath = navigationPath
    }

    @State private var vm = AppStore.this
    @State private var dvm = Downloads.this

    var eligibleAccounts: [AppStore.UserAccount] {
        vm.eligibleAccounts(for: region)
    }

    var account: AppStore.UserAccount? {
        eligibleAccounts.first { $0.id == selection }
    }

    private var selectedRequest: LicenseRequest? {
        account.flatMap { vm.licenseRequest(for: $0, package: archive.package) }
    }

    private var needsSignIn: Bool {
        guard let account else { return false }
        return vm.needsSignIn(account)
    }

    @State private var selection: AppStore.UserAccount.ID = .init()
    @State private var licenseHint: Hint?
    @State private var licensePrompt: LicenseRequest?
    @State private var purchaseID: UUID?
    @State private var hint: Hint?

    let sizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter
    }()

    var formattedSize: String? {
        guard let sizeBytes = archive.package.software.fileSizeBytes.flatMap(Int64.init(_:)) else {
            return nil
        }
        return sizeFormatter.string(fromByteCount: sizeBytes)
    }

    var body: some View {
        Form {
            accountSelector
            if let account, needsSignIn {
                SignInAgainSection(account: account)
            }
            buttons
            packageHeader
            packageDetails
            packageDescription
            if account == nil {
                Section {
                    Text("No account available for this region.")
                        .foregroundStyle(.red)
                } header: {
                    Text("Error")
                } footer: {
                    Text("Please add an account in the Accounts page.")
                }
            }
            pricing
        }
        .formStyle(.grouped)
        .onAppear {
            if account == nil { selection = eligibleAccounts.first?.id ?? .init() }
        }
        .onChange(of: selectedRequest) {
            licensePrompt = nil
            purchaseID = nil
            hint = nil
            licenseHint = nil
        }
        .navigationDestination(for: PackageManifest.self) { manifest in
            PackageView(pkg: manifest)
        }
        .navigationTitle("Select Account")
        .alert("License Required", isPresented: Binding(
            get: { licensePrompt != nil && licensePrompt == selectedRequest && !needsSignIn },
            set: { if !$0 { licensePrompt = nil } }
        ), presenting: licensePrompt) { request in
            var confirmRole: ButtonRole?
            #if compiler(>=6.2)
                if #available(iOS 26.0, macOS 26.0, *) {
                    confirmRole = .confirm
                }
            #endif

            return Group {
                Button("Acquire License", role: confirmRole) {
                    guard request == selectedRequest, purchaseID == nil else { return }
                    let id = UUID()
                    purchaseID = id
                    Task { await acquireLicense(request, id: id) }
                }

                Button("Cancel", role: .cancel) {}
            }
        } message: { request in
            Text(request.prompt(appName: archive.package.software.name, update: false, hideAccount: vm.demoMode))
        }
    }

    private func acquireLicense(_ request: LicenseRequest, id: UUID) async {
        guard purchaseID == id else { return }
        defer { if purchaseID == id { purchaseID = nil } }
        do {
            let result = try await vm.acquireLicense(
                request, package: archive.package,
                selection: { purchaseID == id && !needsSignIn ? selectedRequest : nil }
            )
            guard purchaseID == id, request == selectedRequest else { return }
            hint = nil
            licenseHint = Hint(message: result.message, color: .green)
        } catch {
            guard purchaseID == id, request == selectedRequest, !(error is CancellationError) else { return }
            licenseHint = Hint(message: StoreIssue(error).message(price: request.price), color: .red)
        }
    }

    var packageHeader: some View {
        Section {
            PackageDisplayView(archive: archive.package)
            NavigationLink {
                // Build the archive lazily: constructing it eagerly here runs
                // two synchronous file reads + a JSON decode on every body
                // evaluation, even before the user navigates.
                LazyView(ProductHistoryView(vm: AppPackageArchive(accountID: selection, region: region, package: archive.package)))
            } label: {
                let badgeText = archive.releaseDate.flatMap { date in
                    Text(date.formatted(.relative(presentation: .numeric)))
                }

                Text("Version \(archive.package.software.version)")
                    .badge(badgeText)
            }
        } header: {
            Text("Package")
        }
    }

    var packageDetails: some View {
        Section {
            CopyableRow(label: "Bundle ID", value: archive.package.software.bundleID, monospaced: true)
            // Long values go through LabeledContent, which wraps them under the
            // label; `.badge` squeezes the label away instead.
            CopyableRow(label: "Developer", value: archive.package.software.sellerName)
            if !archive.package.software.primaryGenreName.isEmpty {
                CopyableRow(label: "Category", value: archive.package.software.primaryGenreName)
            }
            if let formattedSize {
                Text("Size")
                    .badge(formattedSize)
            }
            Text("Compatibility")
                .badge("\(archive.package.software.minimumOsVersion)+")
            if archive.package.software.userRatingCount > 0 {
                Text("Rating")
                    .badge("\(String(format: "%.1f", archive.package.software.averageUserRating)) (\(archive.package.software.userRatingCount))")
            }
        } header: {
            Text("Details")
        }
    }

    var packageDescription: some View {
        Section {
            Text(archive.package.software.releaseNotes ?? "")
        } header: {
            Text("What's New")
        }
    }

    var pricing: some View {
        Section {
            Text("\(archive.formattedPrice ?? "N/A")")
            if StoreIssue.licenseRequired.canAcquireLicense(price: archive.price), !needsSignIn {
                Button("Acquire License") {
                    licensePrompt = selectedRequest
                }
                .disabled(account == nil || purchaseID != nil)
            }
        } header: {
            Text("Pricing")
        } footer: {
            if let licenseHint {
                Text(licenseHint.message)
                    .foregroundStyle(licenseHint.color ?? .primary)
            } else if archive.price != 0 {
                Text(StoreIssue.licenseRequired.message(price: archive.price))
            }
        }
    }

    var accountSelector: some View {
        Section {
            Picker("Account", selection: $selection) {
                ForEach(eligibleAccounts) { account in
                    Text(account.account.email)
                        .id(account.id)
                }
            }
            .pickerStyle(.menu)
            .redacted(reason: .placeholder, isEnabled: vm.demoMode)
        } header: {
            Text("Account")
        } footer: {
            Text("You have searched this package with region \(region)")
        }
    }

    var buttons: some View {
        Section {
            if let account, let req = dvm.downloadRequest(for: archive.package, account: account) {
                NavigationLink(value: req) {
                    Text("Show Download")
                }
            } else {
                AsyncButton {
                    guard let target = selectedRequest else { return }
                    do {
                        let request = try await dvm.startDownload(
                            for: archive.package, login: target.login, region: region,
                            stillSelected: { target == selectedRequest }
                        )
                        guard target == selectedRequest else { return }
                        navigationPath.append(request)
                    } catch {
                        guard target == selectedRequest else { return }
                        guard !(error is CancellationError) else { return }
                        let issue = StoreIssue(error)
                        if issue.canAcquireLicense(price: archive.price), !needsSignIn {
                            hint = nil
                            licensePrompt = target
                        } else {
                            hint = Hint(message: issue.downloadMessage(price: archive.price), color: .red)
                        }
                        throw error
                    }
                } label: {
                    Text("Request Download")
                }
                .disabledWhenLoading()
                .disabled(account == nil || needsSignIn || purchaseID != nil)
            }
        } header: {
            Text("Download")
        } footer: {
            if let hint {
                Text(hint.message)
                    .foregroundStyle(hint.color ?? .primary)
            } else {
                Text("Package can be installed later in download page.")
            }
        }
    }
}

extension AppStore.AppPackage {
    var displaySupportedDevicesIcon: String {
        // TODO: assuming iPhone for now
        "iphone"
    }
}

/// Defers building its content until the view is actually rendered, so an
/// expensive destination is not constructed eagerly inside a NavigationLink.
struct LazyView<Content: View>: View {
    private let build: () -> Content

    init(_ build: @autoclosure @escaping () -> Content) {
        self.build = build
    }

    var body: Content {
        build()
    }
}
