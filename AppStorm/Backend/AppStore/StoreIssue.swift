import Foundation
#if canImport(ApplePackage)
    import ApplePackage
#endif

enum StoreIssue: Equatable {
    case licenseRequired
    case expiredSession
    case alreadyOwned
    case other(String)

    init(_ error: Error) {
        switch error {
        case IPAToolError.licenseRequired, ApplePackageError.licenseRequired, StoreDownloadError.rejected("9610", _):
            self = .licenseRequired
        case IPAToolError.passwordTokenExpired,
             StoreDownloadError.rejected("2034", _), StoreDownloadError.rejected("2042", _),
             StoreDownloadError.rejected(_, "Your password has changed."):
            self = .expiredSession
        case IPAToolError.failed("licenseAlreadyExists", _):
            self = .alreadyOwned
        default:
            // ApplePackage.Purchase uses ensureFailed(_:) for purchase failures.
            // A download rejection with code 5002 is not proof of ownership.
            let failure = error as NSError
            guard failure.domain == "ensureFailed(_:)" else {
                self = .other(error.localizedDescription)
                return
            }
            switch failure.localizedDescription {
            case "license not found or app id is invalid (failureType: 9610)":
                self = .licenseRequired
            case "app is already purchased (failureType: 5002)":
                self = .alreadyOwned
            case "password token is expired", "password token is expired (failureType: 2034)",
                 "password token is expired (failureType: 2042)":
                self = .expiredSession
            default:
                self = .other(error.localizedDescription)
            }
        }
    }

    var stopsHistory: Bool {
        self == .licenseRequired || self == .expiredSession
    }

    func canAcquireLicense(price: Double?) -> Bool {
        self == .licenseRequired && price == 0
    }

    func downloadMessage(price: Double?) -> String {
        guard case let .other(details) = self else { return message(price: price) }
        return String(localized: "Unable to retrieve download URL. Please try again later.") + "\n" + details
    }

    func message(price: Double?) -> String {
        switch self {
        case .licenseRequired:
            if price == 0 {
                String(localized: "This account does not have a license for this app. Acquire a license first.")
            } else if let price, price > 0 {
                String(localized: "Only free apps can be licensed here. Buy paid apps in the App Store first.")
            } else {
                String(localized: "Check the app's price in the App Store before acquiring a license.")
            }
        case .alreadyOwned:
            String(localized: "This account already owns a license for this app.")
        case .expiredSession:
            String(localized: "The account session expired. Sign in to this account again.")
        case let .other(message):
            message
        }
    }
}

enum LicenseResult {
    case acquired
    case alreadyOwned

    var message: String {
        switch self {
        case .acquired: String(localized: "Request Succeeded")
        case .alreadyOwned: StoreIssue.alreadyOwned.message(price: 0)
        }
    }

    @MainActor
    static func acquire(price: Double?, purchase: @MainActor () async throws -> Void) async throws -> Self {
        guard StoreIssue.licenseRequired.canAcquireLicense(price: price) else {
            struct PriceError: LocalizedError {
                let errorDescription: String?
            }
            throw PriceError(errorDescription: StoreIssue.licenseRequired.message(price: price))
        }
        do {
            try await purchase()
            return .acquired
        } catch where StoreIssue(error) == .alreadyOwned {
            return .alreadyOwned
        }
    }
}
