//
//  PackageManifest+Version.swift
//  AppStorm
//

import ApplePackage
import Foundation

extension PackageManifest {
    /// The iTunesMetadata Apple returned with this download, which is also
    /// written into the IPA. Empty for records written by very old versions.
    private var metadata: [String: Any]? {
        guard !iTunesMetadata.isEmpty else { return nil }
        return (try? PropertyListSerialization.propertyList(from: iTunesMetadata, format: nil)) as? [String: Any]
    }

    /// Apple's identifier for the downloaded version. It increases with every
    /// release of an app, so it orders versions whose display strings do not.
    var externalVersionID: String? {
        if let pinned = package.externalVersionID, !pinned.isEmpty {
            return pinned
        }
        let identifier = StoreProtocol.string(metadata?["softwareVersionExternalIdentifier"])
        return identifier.isEmpty ? nil : identifier
    }

    /// The version inside the IPA. The catalog version stored with the
    /// request can be older when Apple's catalog lagged behind the download.
    var downloadedVersion: String {
        if let version = metadata?["bundleShortVersionString"] as? String, !version.isEmpty {
            return version
        }
        return package.software.version
    }

    /// Two-letter store region of the account that downloaded this package.
    var region: String? {
        ApplePackage.Configuration.countryCode(for: account.account.store)
    }

    /// True when this record holds the version that `package` names: the same
    /// app, and the same Apple version identifier when both sides know it,
    /// otherwise the same version string.
    func holds(_ package: AppStore.AppPackage) -> Bool {
        guard self.package.id == package.id else { return false }
        if let wanted = package.externalVersionID, !wanted.isEmpty, let held = externalVersionID {
            return wanted == held
        }
        return downloadedVersion == package.software.version
            || self.package.software.version == package.software.version
    }
}

enum VersionOrder {
    /// Compares two releases of the same app: by Apple's version identifiers
    /// when both are known, otherwise by their version strings.
    static func isNewer(
        version: String, externalVersionID: String?,
        than otherVersion: String, otherExternalVersionID: String?,
    ) -> Bool {
        if let lhs = externalVersionID.flatMap(Int64.init), let rhs = otherExternalVersionID.flatMap(Int64.init) {
            return lhs > rhs
        }
        return version.compare(otherVersion, options: [.numeric]) == .orderedDescending
    }
}
