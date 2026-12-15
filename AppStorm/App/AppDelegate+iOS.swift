//
//  AppDelegate+iOS.swift
//  AppStorm
//

#if canImport(UIKit)
    import UIKit

    class AppDelegate: NSObject, UIApplicationDelegate {
        var backgroundTaskIdentifier: UIBackgroundTaskIdentifier = .invalid

        func application(
            _: UIApplication,
            didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil,
        ) -> Bool {
            Task { @MainActor in
                self.observeDownloadCount()
            }
            // The app uses scenes, so UIKit does not call the app delegate's
            // own did-become-active method; the notification still posts.
            // It also posts at launch: each time App Storm opens it compares
            // the update list with the App Store.
            NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main,
            ) { _ in
                Task { @MainActor in
                    UpdateTracker.this.checkIfNeeded()
                }
            }
            return true
        }

        @MainActor
        private func observeDownloadCount() {
            withObservationTracking {
                let count = Downloads.this.runningTaskCount
                UIApplication.shared.isIdleTimerDisabled = count > 0
                BackgroundAudioPlayer.shared.setActive(count > 0)
            } onChange: {
                Task { @MainActor in
                    self.observeDownloadCount()
                }
            }
        }

        func applicationWillResignActive(_: UIApplication) {
            guard Downloads.this.runningTaskCount > 0 else { return }
            let task = UIApplication.shared.beginBackgroundTask(withName: "Downloads") {
                UIApplication.shared.endBackgroundTask(self.backgroundTaskIdentifier)
                self.backgroundTaskIdentifier = .invalid
            }
            backgroundTaskIdentifier = task
        }

        func applicationWillEnterForeground(_: UIApplication) {
            guard backgroundTaskIdentifier != .invalid else { return }
            UIApplication.shared.endBackgroundTask(backgroundTaskIdentifier)
            backgroundTaskIdentifier = .invalid
        }
    }
#endif
