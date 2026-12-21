//
//  Downloads+UI.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/13.
//

import ApplePackage
import Foundation
import SwiftUI

enum DownloadAction: Hashable {
    case suspend
    case resume
    case restart
    case delete
}

@MainActor
extension Downloads {
    func performDownloadAction(for request: PackageManifest, action: DownloadAction) {
        switch action {
        case .suspend:
            suspend(request: request)
        case .resume:
            resume(request: request)
        case .restart:
            restart(request: request)
        case .delete:
            delete(request: request)
        }
    }

    func getAvailableActions(for request: PackageManifest) -> [DownloadAction] {
        switch request.state.status {
        case .pending, .downloading:
            [.suspend, .delete]
        case .paused:
            [.resume, .delete]
        case .failed:
            [.restart, .delete]
        case .finalizing, .completed:
            [.delete]
        }
    }

    func getActionLabel(for action: DownloadAction) -> (title: String, systemImage: String, isDestructive: Bool) {
        switch action {
        case .suspend:
            (String(localized: "Pause"), "stop.fill", false)
        case .resume:
            (String(localized: "Resume"), "play.fill", false)
        case .restart:
            (String(localized: "Restart Download"), "arrow.clockwise", false)
        case .delete:
            (String(localized: "Delete"), "trash", true)
        }
    }
}

extension Downloads {
    /// Resolve only once for equivalent callers. Each caller retains its
    /// own cancellation and account-selection checks until the commit.
    @discardableResult
    func startDownload(
        for package: AppStore.AppPackage, login: AccountLogin, region: String,
        fromHistory: Bool = false, stillSelected: @escaping @MainActor () -> Bool = { true }
    ) async throws -> PackageManifest {
        let store = AppStore.this
        try Task.checkCancellation()
        guard store.isCurrent(login), stillSelected() else { throw CancellationError() }
        guard let account = store.eligibleAccounts(for: region).first(where: { $0.id == login.accountID }) else {
            throw AppStore.AuthenticationError.accountNotFound
        }

        @MainActor func existingRequest(protect: Bool) throws -> PackageManifest? {
            guard let existing = downloadRequest(for: package, account: account) else { return nil }
            if protect {
                existing.retainForHistory()
                try persistNow()
            }
            return existing
        }

        if let existing = try existingRequest(protect: fromHistory) { return existing }
        guard !store.needsSignIn(account) else { throw IPAToolError.passwordTokenExpired }
        let target = DownloadTarget(package: package, account: account)
        return try await resolutions.resolve(
            target, login: login, name: package.software.name, fromHistory: fromHistory,
            stillSelected: { store.isCurrent(login) && stillSelected() }
        ) {
            try await self.resolveDownload(package, login: login)
        } commit: { output, protect in
            guard !store.needsSignIn(account) else { throw IPAToolError.passwordTokenExpired }
            if let existing = try existingRequest(protect: protect) { return existing }
            let request = try PackageManifest(
                account: account, package: package, downloadOutput: output, fromHistory: protect
            )
            try self.add(request: request)
            self.resume(request: request)
            return request
        }
    }

    func resolveDownload(_ package: AppStore.AppPackage, login: AccountLogin) async throws -> ApplePackage.DownloadOutput {
        try await AppStore.this.withAccount(login: login) { account in
            if IPATool.isAvailable {
                try await IPATool.resolveDownload(account: account.requireIPAToolAccount(), package: package)
            } else {
                try await StoreDownloadService.download(account: &account.account, package: package)
            }
        } commit: { _, output in output }
    }
}
