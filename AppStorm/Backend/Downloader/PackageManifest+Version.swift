//
//  PackageManifest+Version.swift
//  AppStorm
//

import ApplePackage
import Foundation

extension DownloadTarget {
    init(package: AppStore.AppPackage, account: AppStore.UserAccount) {
        self.init(
            accountID: account.id,
            region: ApplePackage.Configuration.countryCode(for: account.account.store) ?? "",
            bundleID: package.software.bundleID,
            appID: package.software.id,
            platform: (package.entityType ?? .iPhone).rawValue,
            version: package.software.version,
            externalVersionID: package.externalVersionID
        )
    }
}

extension PackageManifest {
    var externalVersionID: String? {
        downloadTarget?.externalVersionID
    }

    var downloadedVersion: String {
        downloadTarget?.version ?? package.software.version
    }

    /// Use the delivered version for presentation and OTA, but leave the
    /// original catalog version in the persisted package and its file path.
    var downloadedPackage: AppStore.AppPackage {
        var result = package
        result.software.version = downloadedVersion
        result.externalVersionID = externalVersionID
        return result
    }

    var region: String? {
        ApplePackage.Configuration.countryCode(for: account.account.store)
    }
}
