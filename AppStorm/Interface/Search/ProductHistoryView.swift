//
//  ProductHistoryView.swift
//  AppStorm
//
//  Created by luca on 15.09.2025.
//

import ApplePackage
import SwiftUI

struct ProductHistoryView: View {
    @State var vm: AppPackageArchive
    @State private var selectedDownload: PackageManifest?
    @State private var downloadTask: Task<Void, Never>?
    @Environment(\.dismiss) var dismiss

    private var login: AccountLogin? {
        vm.accountIdentifier.flatMap { AppStore.this.login(for: $0) }
    }

    var body: some View {
        let history = vm.history
        Form {
            if login == nil {
                Label("No account for region \(vm.region). Add one in the Accounts page.", systemImage: "person.crop.circle.badge.plus")
                    .foregroundStyle(.secondary)
            } else if let account = AppStore.this.accounts.first(where: { $0.id == vm.accountIdentifier }),
               AppStore.this.needsSignIn(account)
            {
                SignInAgainSection(account: account)
            }
            ForEach(history.identifiers, id: \.self) { key in
                if let pkg = vm.package(for: key) {
                    Menu {
                        Button("Download \(pkg.software.version)") {
                            download(pkg)
                        }
                        .disabled(login == nil || downloadTask != nil)
                    } label: {
                        HStack {
                            Text(pkg.software.version)
                                .foregroundStyle(.accent)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                } else {
                    Button {
                        history.load(.version(key))
                    } label: {
                        HStack {
                            Text(key).foregroundStyle(.secondary)
                            Spacer()
                            if history.retryable.contains(key) {
                                Label("Retry", systemImage: "arrow.clockwise")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(login == nil || history.loading)
                }
            }
        }
        .formStyle(.grouped)
        .overlay {
            if history.loading && history.identifiers.isEmpty {
                ProgressView()
                    .progressViewStyle(.circular)
                    .smallControlSizeOnMac()
            }
        }
        .animation(.default, value: history.identifiers)
        .animation(.default, value: history.items)
        .navigationTitle("Version History")
        .navigationDestination(item: $selectedDownload) { PackageView(pkg: $0) }
        .toolbar {
            ToolbarItem(placement: toolbarPlacement) {
                Menu {
                    Button {
                        history.load(.next)
                    } label: {
                        Label("Load More", systemImage: "arrow.down.circle")
                    }
                    .disabled(history.isComplete)
                    Divider()
                    Button {
                        history.load(.refresh)
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .disabled(login == nil || history.loading)
                .opacity(history.loading ? 0 : 1)
                .overlay {
                    if history.loading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .smallControlSizeOnMac()
                    }
                }
            }
        }
        .alert("Oops", isPresented: Binding(
            get: { history.error != nil },
            set: { if !$0 { history.error = nil } }
        ), presenting: history.error) { error in
            Button("OK") {
                if StoreIssue(error) == .licenseRequired && history.identifiers.isEmpty {
                    dismiss()
                }
            }
        } message: { error in
            Text(StoreIssue(error).message(price: vm.price))
        }
        .onAppear { history.load(.open) }
        .onChange(of: login) {
            cancelRequests()
            history.load(.open)
        }
        .onDisappear { cancelRequests() }
    }

    private func download(_ package: AppStore.AppPackage) {
        guard let login, downloadTask == nil else { return }
        downloadTask = Task {
            defer { if !Task.isCancelled { downloadTask = nil } }
            do {
                let request = try await Downloads.this.startDownload(
                    for: package, login: login, region: vm.region, fromHistory: true
                )
                guard !Task.isCancelled, AppStore.this.isCurrent(login) else { return }
                selectedDownload = request
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, AppStore.this.isCurrent(login) else { return }
                vm.history.error = error
            }
        }
    }

    private func cancelRequests() {
        vm.history.cancel()
        downloadTask?.cancel()
        downloadTask = nil
    }

    private var toolbarPlacement: ToolbarItemPlacement {
        #if os(iOS)
            .topBarTrailing
        #else
            .automatic
        #endif
    }
}
