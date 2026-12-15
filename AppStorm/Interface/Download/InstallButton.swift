//
//  InstallButton.swift
//  AppStorm
//

#if os(iOS)
    import ButtonKit
    import SwiftUI

    /// Installs a downloaded package over the air, then records it in the
    /// update list once the device has fetched the whole package.
    struct InstallButton: View {
        let manifest: PackageManifest
        var title: LocalizedStringKey = "Install"

        @State private var installer: Installer?

        var body: some View {
            AsyncButton {
                let manifest = manifest
                installer = try await Installer(archive: manifest.package, path: manifest.targetLocation) {
                    UpdateTracker.this.record(manifest)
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
