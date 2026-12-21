//
//  InstallButton.swift
//  AppStorm
//

#if os(iOS)
    import ButtonKit
    import SwiftUI

    /// Starts an OTA transfer. Only the user can confirm installation.
    struct InstallButton: View {
        let manifest: PackageManifest
        var title: LocalizedStringKey = "Install"

        @State private var installer: Installer?
        @State private var tracker = UpdateTracker.this

        var body: some View {
            AsyncButton {
                guard let attempt = tracker.beginInstallation(manifest) else { return }
                let token = Downloads.this.beginUse(manifest)
                do {
                    installer = try await Installer(
                        archive: manifest.downloadedPackage, path: manifest.targetLocation,
                        onDelivery: { UpdateTracker.this.delivered(attempt) },
                        onShutdown: { Downloads.this.endUse(token) }
                    )
                } catch {
                    Downloads.this.endUse(token)
                    throw error
                }
            } label: {
                Text(title)
            }
            .disabledWhenLoading()
            .sheet(item: $installer) {
                installer?.destroy()
                installer = nil
            } content: {
                InstallerView(installer: $0)
            }
        }
    }
#endif
