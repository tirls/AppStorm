//
//  InstallerView.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

#if os(iOS)
    import SwiftUI
    import UIKit

    struct InstallerView: View {
        @State var installer: Installer

        var icon: String {
            switch installer.status {
            case .ready:
                "app.gift"
            case .sendingManifest, .sendingPayload:
                "paperplane.fill"
            case .sent:
                "checkmark.circle"
            case .failed:
                "exclamationmark.triangle.fill"
            }
        }

        var text: String {
            switch installer.status {
            case .ready: String(localized: "Ready To Install")
            case .sendingManifest: String(localized: "Sending Manifest...")
            case .sendingPayload: String(localized: "Sending Package...")
            case .sent: String(localized: "Sent, awaiting confirmation")
            case let .failed(error): error.localizedDescription
            }
        }

        var body: some View {
            ZStack {
                Button {
                    if case .ready = installer.status {
                        UIApplication.shared.open(installer.iTunesLink)
                    }
                } label: {
                    VStack(spacing: 32) {
                        ForEach([icon], id: \.self) { icon in
                            Image(systemName: icon)
                                .font(.system(.largeTitle, design: .rounded))
                                .transition(.opacity.combined(with: .scale))
                        }
                        ForEach([text], id: \.self) { text in
                            Text(text)
                                .font(.system(.body, design: .rounded))
                                .transition(.opacity)
                        }
                    }
                }
                .buttonStyle(.plain)
                .onAppear {
                    if case .ready = installer.status {
                        UIApplication.shared.open(installer.iTunesLink)
                    }
                }
                VStack {
                    if case .sent = installer.status {
                        if UpdateTracker.this.saveFailed {
                            Text("Couldn’t save tracking changes. Your downloads are unchanged. Try again.")
                                .foregroundStyle(.red)
                        } else {
                            Text("Check the app on your device, then confirm installation in Downloads → Tracked Apps.")
                        }
                    } else {
                        Text("Keep App Storm open until the package is sent. If the transfer fails while a proxy app is running, let \(LocalCertificateAuthority.hostname) connect directly.")
                    }
                }
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(32)
            }
            .animation(.spring, value: text)
            .animation(.spring, value: icon)
            .onDisappear {
                installer.destroy()
            }
        }
    }
#endif
