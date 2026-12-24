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
            tracker.availableUpdates.filter { tracker.canStartUpdate($0) }
        }

        var body: some View {
            Section {
                ForEach(tracker.availableUpdates) { app in
                    UpdateRow(app: app)
                }
                if !tracker.pending.isEmpty {
                    Text("Confirm installation in Tracked Apps.")
                        .foregroundStyle(.secondary)
                } else if tracker.availableUpdates.isEmpty {
                    Group {
                        if tracker.isChecking {
                            Text("Checking for Updates...")
                        } else if tracker.allUpToDate {
                            Text("All tracked apps are up to date.")
                        } else {
                            Text("No updates to show. See Tracked Apps for details.")
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                NavigationLink {
                    TrackedAppsView()
                } label: {
                    Text("Tracked Apps")
                        .badge(tracker.trackedCount)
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
                if tracker.hasCheckFailures {
                    Text("Some update checks failed. Pull down to retry.")
                        .foregroundStyle(.orange)
                }
                if let attempt = tracker.lastAttempt {
                    let time = attempt.formatted(date: .abbreviated, time: .shortened)
                    Text("Last attempt: \(time)")
                }
            }
        }
    }

    struct CatalogFailureNotice: View {
        let app: TrackedApp

        var body: some View {
            if app.failedAt != nil {
                Group {
                    if let checked = app.checkedAt {
                        let time = checked.formatted(date: .abbreviated, time: .shortened)
                        Text("Check failed. Last successful check: \(time)")
                    } else {
                        Text("Update check failed.")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.orange)
            }
        }
    }

    struct UpdateRow: View {
        let app: TrackedApp

        @State private var tracker = UpdateTracker.this
        @State private var downloads = Downloads.this
        @State private var showsNotes = false
        @State private var isSigningIn = false
        @State private var licensePrompt: UpdateTracker.UpdateAttempt?

        private var versionChange: String {
            guard let latest = app.latest else { return app.installedVersion }
            if app.installedVersion == latest.version, let installedID = app.installedExternalVersionID {
                return "\(latest.version) (\(installedID) → \(latest.externalVersionID))"
            }
            return "\(app.installedVersion) → \(latest.version)"
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    AppIconView(artworkURL: app.software.artworkUrl, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.software.name)
                            .bold()
                            .lineLimit(1)
                        Text(versionChange)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    action
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                CatalogFailureNotice(app: app)
                if tracker.account(for: app)?.id != app.accountEmail {
                    let eligible = AppStore.this.eligibleAccounts(for: app.region)
                    if eligible.isEmpty {
                        Text(UpdateTracker.UpdateError.noAccount(app.region).localizedDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Menu {
                            ForEach(eligible) { account in
                                Button(account.id) { tracker.selectAccount(account.id, for: app) }
                            }
                        } label: {
                            if let selected = tracker.account(for: app) {
                                Text(selected.id)
                            } else {
                                Text("Select Account")
                            }
                        }
                        .font(.footnote)
                        .redacted(reason: .placeholder, isEnabled: AppStore.this.demoMode)
                    }
                }
                if let notes = app.latest?.releaseNotes {
                    Text(notes)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(showsNotes ? nil : 2)
                        .onTapGesture { showsNotes.toggle() }
                }
                if let issue = tracker.attempt(for: app)?.issue {
                    Text(issue.message(price: app.software.price))
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .alert("License Required", isPresented: Binding(
                get: { licensePrompt != nil && licensePrompt == tracker.attempt(for: app) },
                set: { if !$0 { licensePrompt = nil } }
            ), presenting: licensePrompt) { prompt in
                Button("Acquire License") {
                    Task { try? await tracker.startUpdate(app, confirming: prompt) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { prompt in
                Text(prompt.request.prompt(appName: app.software.name, update: true, hideAccount: AppStore.this.demoMode))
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
                case .finalizing:
                    ProgressView()
                        .accessibilityLabel("Preparing package…")
                case .pending, .downloading:
                    ProgressView(value: manifest.state.percent)
                        .frame(width: 60)
                }
            } else if let account = tracker.account(for: app), AppStore.this.needsSignIn(account) {
                Button("Sign In Again") { isSigningIn = true }
                    .sheet(isPresented: $isSigningIn) {
                        SignInAgainSheet(email: account.account.email)
                    }
            } else if let attempt = tracker.attempt(for: app), attempt.issue == nil {
                ProgressView()
            } else if let attempt = tracker.attempt(for: app),
                      attempt.issue?.canAcquireLicense(price: attempt.request.price) == true {
                Button("Acquire License") { licensePrompt = attempt }
            } else if tracker.account(for: app) != nil {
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
