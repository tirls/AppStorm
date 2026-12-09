//
//  main.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import Digger
import Logging
import SwiftUI

// Before anything logs: keep the previous session's log (to read after a crash)
// and capture stderr, where the Go and Swift runtimes report fatal errors.
LogManager.startSession()

LoggingSystem.bootstrap { label in
    LogManagerHandler(label: label)
}

let logger = {
    var logger = Logger(label: "io.github.tirls.appstorm")
    logger.logLevel = .debug
    return logger
}()

APLogger.verbose = false
APLogger.logger = Logger(label: "io.github.tirls.appstorm.applepackage")

// Shown on the welcome screen, e.g. "4.3.1 (234)". Both values come from
// Configuration/Version.xcconfig, set per commit by Resources/Scripts/version.sh.
let version = {
    let info = Bundle.main.infoDictionary
    let marketing = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    return "\(marketing) (\(build))"
}()

let bundleIdentifier = Bundle.main.bundleIdentifier!
logger.info("App Storm \(bundleIdentifier) \(version) starting up...")
logger.info("Platform: \(ProcessInfo.processInfo.operatingSystemVersionString)")

private let availableDirectories = FileManager
    .default
    .urls(for: .documentDirectory, in: .userDomainMask)
let documentsDirectory = availableDirectories[0]
    .appendingPathComponent("AppStorm")
let temporaryDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent(bundleIdentifier)

// The directories must exist before module-scope singletons touch them, so
// these stay on the launch path.
try? FileManager.default.createDirectory(at: documentsDirectory, withIntermediateDirectories: true)
try? FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

// Pruning empty leftover directories and warming up hostName are not needed
// before the first frame; keep the recursive scans off the launch path.
Task.detached(priority: .background) {
    for base in [documentsDirectory, temporaryDirectory] {
        let enumerator = FileManager.default.enumerator(atPath: base.path)
        while let file = enumerator?.nextObject() as? String {
            let path = base.appendingPathComponent(file)
            if let content = try? FileManager.default.contentsOfDirectory(atPath: path.path),
               content.isEmpty
            {
                try? FileManager.default.removeItem(at: path)
            }
        }
    }
    _ = ProcessInfo.processInfo.hostName
}

DiggerManager.shared.maxConcurrentTasksCount = 3
DiggerManager.shared.startDownloadImmediately = true

#if os(iOS)
    Task.detached {
        _ = try await Installer(certificateAtPath: Installer.ca.path)
    }
#endif

App.main()

private struct App: SwiftUI.App {
    #if canImport(UIKit)
        @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    #endif

    #if canImport(AppKit) && !canImport(UIKit)
        @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    #endif

    var body: some Scene {
        #if os(macOS)
            WindowGroup(id: "main-window") {
                MainView()
            }
            .windowResizability(.contentSize)
            .commands { SidebarMenuCommands() }
        #else
            WindowGroup(id: "main-window") {
                if #available(iOS 26.0, *) {
                    NewMainView()
                } else {
                    MainView()
                }
            }
        #endif
    }
}
