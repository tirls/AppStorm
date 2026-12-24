//
//  DownloadView.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

import SwiftUI

struct DownloadView: View {
    @State private var vm = Downloads.this
    #if os(iOS)
        @State private var tracker = UpdateTracker.this
    #endif

    private var isEmpty: Bool {
        #if os(iOS)
            vm.manifests.isEmpty && vm.resolutions.pending.isEmpty && tracker.trackedCount == 0
        #else
            vm.manifests.isEmpty && vm.resolutions.pending.isEmpty
        #endif
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Downloads")
        }
    }

    private var content: some View {
        Group {
            if isEmpty {
                ContentUnavailableView(
                    label: {
                        Label("No Downloads", systemImage: "arrow.down.circle")
                    },
                    description: {
                        Text("Search for an app or add a download link to get started.")
                    },
                    actions: {
                        NavigationLink("Add Download") {
                            AddDownloadView()
                        }
                    },
                )
                .padding()
            } else {
                Form {
                    #if os(iOS)
                        if tracker.trackedCount > 0 {
                            UpdatesSection()
                        }
                    #endif
                    Section {
                        packageList
                    } header: {
                        #if os(iOS)
                            if tracker.trackedCount > 0, (!vm.manifests.isEmpty || !vm.resolutions.pending.isEmpty) {
                                Text("Downloads")
                            }
                        #endif
                    }
                }
                #if os(iOS)
                .refreshable {
                    await tracker.checkForUpdates()
                }
                #endif
            }
        }
        .formStyle(.grouped)
        .alert("Couldn’t remove all selected downloads. Check the Downloads list and try again.", isPresented: $vm.deletionFailed) {
            Button("OK") {}
        }
        .navigationDestination(for: PackageManifest.self) { manifest in
            PackageView(pkg: manifest)
        }
        .toolbar {
            NavigationLink(destination: AddDownloadView()) {
                Image(systemName: "plus")
            }
        }
    }

    @ViewBuilder
    private var packageList: some View {
        ForEach(vm.resolutions.pending) { request in
            HStack {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading) {
                    Text(request.name)
                    Text("Requesting download…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .destructive) { vm.resolutions.cancel(request.id) }
                    .buttonStyle(.borderless)
            }
        }
        ForEach(vm.manifests, id: \.id) { req in
            PackageManifestRow(manifest: req)
        }
    }
}

private struct PackageManifestRow: View {
    let manifest: PackageManifest
    @State private var vm = Downloads.this

    var body: some View {
        NavigationLink(value: manifest) {
            VStack(spacing: 8) {
                ArchivePreviewView(archive: manifest.downloadedPackage)
                SimpleProgress(progress: manifest.state.percent)
                    .animation(.interactiveSpring, value: manifest.state.percent)
                HStack {
                    Text(manifest.hint)
                    Spacer()
                    Text(manifest.creation.formatted())
                }
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            let actions = vm.getAvailableActions(for: manifest)
            ForEach(actions, id: \.self) { action in
                let label = vm.getActionLabel(for: action)
                Button(role: label.isDestructive ? .destructive : .none) {
                    vm.performDownloadAction(for: manifest, action: action)
                } label: {
                    Label(label.title, systemImage: label.systemImage)
                }
            }
        }
    }
}

extension PackageManifest {
    var hint: String {
        if let error = state.error {
            return error
        }
        return switch state.status {
        case .pending:
            String(localized: "Pending...")
        case .downloading:
            [
                String(Int(state.percent * 100)) + "%",
                state.speed.isEmpty ? "" : state.speed + "/s",
            ]
            .compactMap(\.self)
            .joined(separator: " ")
        case .finalizing:
            String(localized: "Preparing package…")
        case .paused:
            String(localized: "Paused")
        case .completed:
            String(localized: "Completed")
        case .failed:
            String(localized: "Failed")
        }
    }
}
