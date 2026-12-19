//
//  UpdatesSection.swift
//  AppStorm
//
//  The top of the Downloads page: updates for apps installed from App Storm.
//

#if os(iOS)
    import ButtonKit
    import Kingfisher
    import SwiftUI

    struct UpdatesSection: View {
        @State private var tracker = UpdateTracker.this

        private var pendingUpdates: [TrackedApp] {
            tracker.availableUpdates.filter { tracker.updateDownload(for: $0) == nil }
        }

        var body: some View {
            Section {
                ForEach(tracker.availableUpdates) { app in
                    UpdateRow(app: app)
                }
                if tracker.availableUpdates.isEmpty {
                    Text(tracker.isChecking ? "Checking for Updates..." : "All tracked apps are up to date.")
                        .foregroundStyle(.secondary)
                }
                NavigationLink {
                    TrackedAppsView()
                } label: {
                    Text("Tracked Apps")
                        .badge(tracker.apps.count)
                }
            } header: {
                HStack {
                    Text("Updates")
                    Spacer()
                    if tracker.isChecking {
                        ProgressView()
                            .controlSize(.small)
                    } else if pendingUpdates.count > 1 {
                        AsyncButton {
                            await tracker.updateAll()
                        } label: {
                            Text("Update All")
                        }
                        .font(.footnote)
                        .textCase(nil)
                    }
                }
            } footer: {
                if let error = tracker.checkError {
                    Text(error)
                        .foregroundStyle(.red)
                } else if let lastCheck = tracker.lastCheck {
                    Text("Last checked \(lastCheck.formatted(date: .omitted, time: .shortened)). Pull down to check again.")
                }
            }
        }
    }

    struct UpdateRow: View {
        let app: TrackedApp

        @State private var tracker = UpdateTracker.this
        @State private var downloads = Downloads.this
        @State private var showsNotes = false

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    AppIconView(artworkURL: app.software.artworkUrl, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.software.name)
                            .bold()
                            .lineLimit(1)
                        Text("\(app.installedVersion) → \(app.latest?.version ?? "")")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    action
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                if let notes = app.latest?.releaseNotes {
                    Text(notes)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(showsNotes ? nil : 2)
                        .onTapGesture { showsNotes.toggle() }
                }
                if let error = tracker.updateErrors[app.bundleID] {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .contextMenu {
                Button {
                    tracker.ignoreLatest(of: app)
                } label: {
                    Label("Ignore This Version", systemImage: "eye.slash")
                }
                Button(role: .destructive) {
                    tracker.stopTracking(bundleID: app.bundleID)
                } label: {
                    Label("Stop Tracking", systemImage: "minus.circle")
                }
            }
        }

        @ViewBuilder
        private var action: some View {
            if let manifest = tracker.updateDownload(for: app) {
                switch manifest.state.status {
                case .completed:
                    InstallButton(manifest: manifest)
                case .failed:
                    Button("Retry") {
                        downloads.restart(request: manifest)
                    }
                case .paused:
                    Button("Resume") {
                        downloads.resume(request: manifest)
                    }
                case .pending, .downloading:
                    ProgressView(value: manifest.state.percent)
                        .frame(width: 60)
                }
            } else if tracker.licenseNeeded.contains(app.bundleID) {
                AsyncButton {
                    try await tracker.acquireLicenseAndUpdate(app)
                } label: {
                    Text("Acquire License")
                }
            } else {
                AsyncButton {
                    try await tracker.startUpdate(app)
                } label: {
                    Text("Update")
                }
            }
        }
    }

    struct AppIconView: View {
        let artworkURL: String
        var size: CGFloat = 44

        var body: some View {
            KFImage(URL(string: artworkURL))
                .setProcessor(DownsamplingImageProcessor(size: CGSize(width: size, height: size)))
                .scaleFactor(UIScreen.main.scale)
                .cacheOriginalImage()
                .antialiased(true)
                .resizable()
                .clipShape(.rect(cornerRadius: 0.2184466 * size))
                .frame(width: size, height: size)
                .shadow(radius: 1)
        }
    }
#endif
