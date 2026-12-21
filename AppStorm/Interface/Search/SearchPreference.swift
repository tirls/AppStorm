import Foundation

enum SearchPreference: String, CaseIterable {
    case searchKey, searchRegion, recentSearches, searchResults

    static func reset(in defaults: UserDefaults = .standard) {
        for key in allCases {
            defaults.removeObject(forKey: key.rawValue)
        }
    }
}
