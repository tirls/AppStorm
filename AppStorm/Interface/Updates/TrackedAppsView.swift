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
                if tracker.saveFailed {
                    TrackingSaveError()
                }
                if !tracker.pending.isEmpty {
                    Section("Sent, awaiting confirmation") {
                        ForEach(tracker.pending) { attempt in
                            PendingInstallationRow(attempt: attempt)
                        }
                    }
                }
                if tracker.trackedCount == 0 {
                    ContentUnavailableView(
                        "No Tracked Apps",
                        systemImage: "arrow.triangle.2.circlepath",
                        description: Text("Mark a download as installed to check for updates each time App Storm opens."),
                    )
                } else if !tracker.apps.isEmpty {
                    Section {
                        ForEach(tracker.sortedApps) { app in
                            TrackedAppRow(app: app)
                        }
                    } footer: {
                        Text("Swipe left to stop tracking an app. Mark a download as installed to add it back.")
                    }
                }

                Section {
                    Toggle("Remove Older Downloads After Updating", isOn: $tracker.removesOlderDownloads)
                } footer: {
                    Text("After you confirm an upgrade, App Storm can remove older downloads from the same account, region, and platform. Downloads you chose from version history are kept.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Tracked Apps")
            .refreshable {
                await tracker.checkForUpdates()
            }
        }
    }

    private struct TrackingSaveError: View {
        var body: some View {
            Text("Couldn’t save tracking changes. Your downloads are unchanged. Try again.")
                .font(.footnote)
                .foregroundStyle(.red)
        }
    }

    private func version(_ display: String, build: String?) -> String {
        guard let build, !build.isEmpty else { return display }
        return "\(display) (\(build))"
    }

    private struct PendingInstallationRow: View {
        let attempt: InstallationAttempt
        @State private var tracker = UpdateTracker.this
        @State private var reviewing = false

        private var details: String {
            let target = attempt.target
            let display = version(target.version, build: target.externalVersionID)
            return [display, target.region, target.platform].filter { !$0.isEmpty }.joined(separator: " · ")
        }

        var body: some View {
            Button {
                reviewing = true
            } label: {
                HStack(spacing: 10) {
                    AppIconView(artworkURL: attempt.software.artworkUrl, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(attempt.software.name).bold()
                        Text(details)
                            .font(.footnote)
                        Text(attempt.target.accountID)
                            .font(.footnote)
                            .redacted(reason: .placeholder, isEnabled: AppStore.this.demoMode)
                        Text("Review Installation")
                            .font(.footnote)
                            .foregroundStyle(.tint)
                    }
                }
            }
            .buttonStyle(.plain)
            .alert("Is this version installed on this device?", isPresented: $reviewing) {
                Button("Confirm Installation") { tracker.confirm(attempt) }
                Button("Installation Failed") { tracker.failed(attempt) }
                Button("Later", role: .cancel) {}
            } message: {
                let email = AppStore.this.demoMode ? "••••••" : attempt.target.accountID
                Text(verbatim: "\(attempt.software.name)\n\(details)\n\(email)")
            }
            .swipeActions {
                Button("Stop Tracking", role: .destructive) {
                    tracker.stopTracking(bundleID: attempt.target.bundleID)
                }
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
                    let display = version(app.installedVersion, build: app.installedExternalVersionID)
                    Group {
                        if app.isLegacy {
                            Text("Unconfirmed record: \(display) · \(app.region)")
                        } else {
                            Text("Confirmed: \(display) · \(app.region)")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    Text(app.accountEmail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .redacted(reason: .placeholder, isEnabled: vm.demoMode)
                    CatalogFailureNotice(app: app)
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
            } else if app.failedAt != nil {
                EmptyView()
            } else if app.latest == nil, app.checkedAt != nil {
                Text("Not returned this time")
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
                if tracker.saveFailed {
                    TrackingSaveError()
                }
                LabeledContent("Downloaded Version", value: version(manifest.downloadedVersion, build: manifest.externalVersionID))
                if let tracked = tracker.tracked(bundleID: manifest.package.software.bundleID) {
                    let display = version(tracked.installedVersion, build: tracked.installedExternalVersionID)
                    if tracked.isLegacy {
                        LabeledContent("Unconfirmed Record", value: display)
                    } else {
                        LabeledContent("Installed Version", value: display)
                    }
                    if tracked.manifestID != manifest.id {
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
                Text("After you verify that this version is installed on your device, mark it as installed to track updates.")
            }
        }
    }
#endif
