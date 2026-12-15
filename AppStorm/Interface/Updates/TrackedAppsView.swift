//
//  TrackedAppsView.swift
//  AppStorm
//
//  Every app in the update list, with the version installed and its status.
//

#if os(iOS)
    import SwiftUI

    struct TrackedAppsView: View {
        @State private var tracker = UpdateTracker.this

        var body: some View {
            Form {
                if tracker.apps.isEmpty {
                    ContentUnavailableView(
                        "No Tracked Apps",
                        systemImage: "arrow.triangle.2.circlepath",
                        description: Text("Apps you install from App Storm are added here and checked for updates each time App Storm opens."),
                    )
                } else {
                    Section {
                        ForEach(tracker.sortedApps) { app in
                            TrackedAppRow(app: app)
                        }
                    } footer: {
                        Text("Swipe left to stop tracking an app. Installing it from App Storm again adds it back.")
                    }
                }

                Section {
                    Toggle("Remove Older Downloads After Updating", isOn: $tracker.removesOlderDownloads)
                } footer: {
                    Text("When an update is installed, delete downloaded packages of older versions of that app.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Tracked Apps")
            .refreshable {
                await tracker.checkForUpdates()
            }
        }
    }

    private struct TrackedAppRow: View {
        let app: TrackedApp

        @State private var tracker = UpdateTracker.this
        @State private var vm = AppStore.this

        var body: some View {
            HStack(spacing: 10) {
                AppIconView(artworkURL: app.software.artworkUrl, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.software.name)
                        .bold()
                        .lineLimit(1)
                    Text("Installed \(app.installedVersion) · \(app.region)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(app.accountEmail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .redacted(reason: .placeholder, isEnabled: vm.demoMode)
                }
                Spacer()
                status
                    .font(.footnote)
                    .multilineTextAlignment(.trailing)
            }
            .swipeActions {
                Button(role: .destructive) {
                    tracker.stopTracking(bundleID: app.bundleID)
                } label: {
                    Label("Stop Tracking", systemImage: "minus.circle")
                }
                if app.isIgnoringLatest {
                    Button {
                        tracker.stopIgnoring(app)
                    } label: {
                        Label("Stop Ignoring", systemImage: "eye")
                    }
                    .tint(.accentColor)
                }
            }
        }

        @ViewBuilder
        private var status: some View {
            if app.hasUpdate, let latest = app.latest {
                Text("Update \(latest.version)")
                    .foregroundStyle(.accent)
            } else if app.isIgnoringLatest, let latest = app.latest {
                Text("Ignoring \(latest.version)")
                    .foregroundStyle(.secondary)
            } else if app.isUnavailable == true {
                Text("Not available in \(app.region)")
                    .foregroundStyle(.orange)
            } else if app.latest == nil {
                Text("Not checked")
                    .foregroundStyle(.secondary)
            } else {
                Text("Up to date")
                    .foregroundStyle(.green)
            }
        }
    }

    /// In a downloaded package's page: whether its app is in the update list,
    /// and a way to add it when it was installed another way.
    struct UpdateTrackingSection: View {
        let manifest: PackageManifest

        @State private var tracker = UpdateTracker.this

        var body: some View {
            Section {
                if let tracked = tracker.tracked(bundleID: manifest.package.software.bundleID) {
                    LabeledContent("Installed Version", value: tracked.installedVersion)
                    if tracked.installedVersion != manifest.downloadedVersion {
                        Button("Mark This Version as Installed") {
                            tracker.record(manifest)
                        }
                    }
                    Button("Stop Tracking", role: .destructive) {
                        tracker.stopTracking(bundleID: tracked.bundleID)
                    }
                } else {
                    Button("Mark as Installed and Track Updates") {
                        tracker.record(manifest)
                    }
                }
            } header: {
                Text("Update Tracking")
            } footer: {
                Text("Installing from App Storm adds the app to the update list. Mark it yourself after installing with AirDrop or with an earlier version of App Storm.")
            }
        }
    }
#endif
