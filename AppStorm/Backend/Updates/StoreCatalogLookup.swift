//
//  StoreCatalogLookup.swift
//  AppStorm
//

import ApplePackage
import Foundation

/// Current App Store versions of many apps at once, without an account.
///
/// Uses the catalog lookup Apple's device management clients use. Unlike the
/// iTunes Search API it is not served from a lagging cache, it accepts a
/// comma-separated list of app IDs, and it returns the version's external
/// identifier along with its display version and release notes. Apps that are
/// not sold in the region are left out of the reply.
enum StoreCatalogLookup {
    struct Release: Codable, Hashable {
        var version: String
        var externalVersionID: String
        var releaseNotes: String?
        var releaseDate: String?
    }

    enum LookupError: LocalizedError {
        case response(Int)

        var errorDescription: String? {
            switch self {
            case let .response(status):
                String(localized: "The App Store returned an invalid response (HTTP \(status)).")
            }
        }
    }

    /// IDs per request; the endpoint answers 60 without complaint.
    private static let batchSize = 50

    static func lookup(appIDs: [Int64], region: String, platform: EntityType) async throws -> [Int64: Release] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        var releases: [Int64: Release] = [:]
        let ids = Array(Set(appIDs)).sorted()
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            let batch = Array(ids[start ..< min(start + batchSize, ids.count)])
            let data = try await fetch(session: session, appIDs: batch, region: region, platform: platform)
            releases.merge(parse(data), uniquingKeysWith: { _, new in new })
        }
        return releases
    }

    private static func fetch(session: URLSession, appIDs: [Int64], region: String, platform: EntityType) async throws -> Data {
        var url = URLComponents(string: "https://uclient-api.itunes.apple.com/WebObjects/MZStorePlatform.woa/wa/lookup")!
        url.queryItems = [
            URLQueryItem(name: "version", value: "2"),
            URLQueryItem(name: "id", value: appIDs.map(String.init).joined(separator: ",")),
            URLQueryItem(name: "p", value: "mdm-lockup"),
            URLQueryItem(name: "caller", value: "MDM"),
            URLQueryItem(name: "platform", value: platform == .appleTV ? "atv9" : "enterprisestore"),
            URLQueryItem(name: "cc", value: region.lowercased()),
            URLQueryItem(name: "l", value: "en"),
        ]
        var request = URLRequest(url: url.url!)
        request.setValue(ApplePackage.Configuration.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        logger.info("update check: catalog region=\(region) apps=\(appIDs.count) HTTP=\(status) bytes=\(data.count)")
        guard status == 200 else { throw LookupError.response(status) }
        return data
    }

    static func parse(_ data: Data) -> [Int64: Release] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [String: Any]
        else { return [:] }
        var releases: [Int64: Release] = [:]
        for (key, value) in results {
            guard let appID = Int64(key),
                  let item = value as? [String: Any],
                  let offers = item["offers"] as? [[String: Any]]
            else { continue }
            for offer in offers {
                let version = offer["version"] as? [String: Any]
                let display = StoreProtocol.string(version?["display"])
                var identifier = StoreProtocol.string(version?["externalId"])
                if identifier.isEmpty, let parameters = offer["buyParams"] as? String {
                    let components = URLComponents(string: "?" + parameters)
                    identifier = components?.queryItems?.first { $0.name == "appExtVrsId" }?.value ?? ""
                }
                guard !display.isEmpty, !identifier.isEmpty,
                      identifier.allSatisfy({ $0.isASCII && $0.isNumber })
                else { continue }
                let notes = (item["whatsNew"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                releases[appID] = Release(
                    version: display,
                    externalVersionID: identifier,
                    releaseNotes: notes?.isEmpty == false ? notes : nil,
                    releaseDate: item["latestVersionReleaseDate"] as? String,
                )
                break
            }
        }
        return releases
    }
}
