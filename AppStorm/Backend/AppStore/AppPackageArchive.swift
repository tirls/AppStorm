//
//  AppPackageArchive.swift
//  AppStorm
//
//  Created by luca on 15.09.2025.
//

import ApplePackage
import Foundation
import OrderedCollections

@MainActor
@Observable
class AppPackageArchive {
    @ObservationIgnored
    let accountIdentifier: String?
    @ObservationIgnored
    let region: String

    var package: AppStore.AppPackage

    @ObservationIgnored
    private(set) lazy var history = makeHistory()

    init(accountID: String?, region: String, package: AppStore.AppPackage) {
        accountIdentifier = accountID
        self.region = region
        self.package = package
    }

    private func makeHistory() -> VersionHistory<AppStore.UserAccount, VersionMetadata> {
        let package = self.package
        // Keep the existing keys and OrderedDictionary encoding for old archives.
        let packageIdentifier = [package.id, package.software.bundleID.lowercased(), region, (package.entityType ?? .iPhone).rawValue]
            .joined()
            .lowercased()
        var items = Persist<OrderedDictionary<String, VersionMetadata>>(key: "\(packageIdentifier).versions", defaultValue: [:])
        var identifiers = Persist<[String]>(key: "\(packageIdentifier).versionNumbers", defaultValue: [])

        return VersionHistory(
            sessions: AppStore.this.sessions, accountID: accountIdentifier, readOnly: IPATool.isAvailable,
            identifiers: identifiers.wrappedValue,
            items: Dictionary(uniqueKeysWithValues: items.wrappedValue.map { ($0.key, $0.value) }),
            versions: { account in
                let versions: [String]
                if IPATool.isAvailable {
                    versions = try await IPATool.versions(account: account.requireIPAToolAccount(), package: package)
                } else {
                    versions = try await StoreDownloadService.versions(account: &account.account, package: package)
                }
                return Array(versions.reversed())
            },
            metadata: { account, id in
                if IPATool.isAvailable {
                    return try await IPATool.versionMetadata(account: account.requireIPAToolAccount(), package: package, versionID: id)
                }
                return try await StoreDownloadService.versionMetadata(account: &account.account, package: package, versionID: id)
            },
            stopsBatch: { StoreIssue($0).stopsHistory },
            save: { ids, metadata in
                if identifiers.wrappedValue != ids { identifiers.wrappedValue = ids }
                items.wrappedValue = OrderedDictionary(uniqueKeysWithValues: metadata)
            }
        )
    }

    func package(for externalVersion: String) -> AppStore.AppPackage? {
        guard let metadata = history.items[externalVersion] else { return nil }
        var pkg = package
        pkg.software.version = metadata.displayVersion
        pkg.externalVersionID = externalVersion
        return pkg
    }
}

extension AppPackageArchive {
    var version: String {
        package.software.version
    }

    var releaseDate: Date? {
        package.releaseDate
    }

    var releaseNotes: String? {
        package.software.releaseNotes
    }

    var formattedPrice: String? {
        package.software.formattedPrice
    }

    var price: Double? {
        package.software.price
    }

    var downloadOutput: DownloadOutput? {
        get { package.downloadOutput }
        set { package.downloadOutput = newValue }
    }
}
