//
//  AppLinks.swift
//  AppStorm
//

import Foundation

/// Where this build of App Storm is developed and released.
enum AppLinks {
    static let repository = URL(string: "https://github.com/tirls/AppStorm")!
    static let latestRelease = URL(string: "https://github.com/tirls/AppStorm/releases/latest")!

    static func ipatoolCommit(_ revision: String) -> URL? {
        URL(string: "https://github.com/majd/ipatool/commit/\(revision)")
    }
}
