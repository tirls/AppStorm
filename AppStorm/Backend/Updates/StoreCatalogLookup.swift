//
//  StoreCatalogLookup.swift
//  AppStorm
//

import ApplePackage
import Foundation

/// Fetch one batch without using any account's Store session.
enum StoreCatalogLookup {
    enum LookupError: LocalizedError {
        case response(Int)

        var errorDescription: String? {
            switch self {
            case let .response(status):
                String(localized: "The App Store returned an invalid response (HTTP \(status)).")
            }
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }()

    static func fetch(_ batch: UpdateCatalog.Batch) async throws -> Data {
        let region = batch.region
        let appIDs = batch.appIDs
        var url = URLComponents(string: "https://uclient-api.itunes.apple.com/WebObjects/MZStorePlatform.woa/wa/lookup")!
        url.queryItems = [
            URLQueryItem(name: "version", value: "2"),
            URLQueryItem(name: "id", value: appIDs.map(String.init).joined(separator: ",")),
            URLQueryItem(name: "p", value: "mdm-lockup"),
            URLQueryItem(name: "caller", value: "MDM"),
            URLQueryItem(name: "platform", value: batch.platform == EntityType.appleTV.rawValue ? "atv9" : "enterprisestore"),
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
}
