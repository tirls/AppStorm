import Foundation

enum IPAToolError: LocalizedError, Equatable {
    case unavailable
    case authCodeRequired
    case passwordTokenExpired
    case licenseRequired
    case canceled
    case failed(code: String, message: String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            String(localized: "This build does not include the ipatool Store engine.")
        case .authCodeRequired:
            String(localized: "A verification code is required. Enter the code sent to your trusted device.")
        case .passwordTokenExpired:
            String(localized: "The account session expired. Sign in to this account again.")
        case .licenseRequired:
            String(localized: "This account does not have a license for this app. Acquire a license first.")
        case .canceled:
            String(localized: "The request was canceled.")
        case let .failed(code, message):
            Self.describe(code: code, message: message)
        }
    }

    /// Turns ipatool's English error text into an explanation with a next step.
    /// The original text is kept on a second line for diagnosis, except where
    /// the code alone says everything.
    private static func describe(code: String, message: String) -> String {
        switch code {
        case "licenseAlreadyExists":
            return String(localized: "This account already owns a license for this app. You can download it directly.")
        case "subscriptionRequired":
            return String(localized: "This app requires a subscription (for example Apple Arcade), so a free license cannot be acquired.")
        case "temporarilyUnavailable":
            return String(localized: "This app is temporarily unavailable in this region. Try again later or use an account from another region.")
        case "appNotFound":
            return String(localized: "The app was not found in this region's App Store. It may have been removed or is not offered in this region.")
        case "invalidRequest":
            return String(localized: "App Storm sent an invalid request. Export the log from Settings and report it.")
        case "invalidResponse", "invalidPackage":
            return message // already localized by IPATool.swift
        default:
            break
        }

        let lowered = message.lowercased()
        let summary: String
        func contains(_ needles: String...) -> Bool { needles.contains { lowered.contains($0) } }

        if contains("account is disabled") {
            summary = String(localized: "This Apple ID is disabled or locked. Unlock it at iforgot.apple.com, then try again.")
        } else if contains("did not complete verification") {
            summary = String(localized: "Apple did not accept the verification code. Request a new six-digit code and try again.")
        } else if contains("six digits") {
            summary = String(localized: "The verification code must be exactly six digits.")
        } else if contains("rate limited", "requested a wait longer") {
            summary = String(localized: "Apple is limiting sign-in attempts. Wait a while before trying again.")
        } else if contains("no usable authentication response") {
            summary = String(localized: "Apple did not return a usable sign-in response. Try again later, or from another network (for example with your proxy or VPN turned off).")
        } else if contains("terms") {
            summary = String(localized: "The updated App Store terms could not be accepted automatically. Sign in to the App Store on an Apple device with this account, accept the terms, then try again.")
        } else if contains("storefront") {
            summary = String(localized: "The account's region does not match this store and could not be corrected automatically. Sign in to this account again, then retry.")
        } else if contains("paid apps") {
            summary = String(localized: "Only free apps can be licensed here. Buy paid apps in the App Store first.")
        } else if contains("sap assets", "apple components", "remote image", "restore image") {
            summary = String(localized: "Downloading the Apple components failed. Check the network and try again; the first use downloads several hundred MB.")
        } else if contains("deadline exceeded", "timeout", "timed out", "connection reset", "connection refused",
                           "no such host", "network is unreachable", "tls handshake", "broken pipe", "unexpected eof")
        {
            summary = String(localized: "The network connection failed or timed out. Check the network and try again.")
        } else if contains("failed to purchase app", "something went wrong") {
            summary = String(localized: "The App Store rejected the request without giving a reason. Try again later.")
        } else if let range = message.range(of: "received error: ") {
            let storeMessage = String(message[range.upperBound...])
            return String(localized: "The App Store returned: \(storeMessage)")
        } else {
            summary = String(localized: "The request failed.")
        }
        return summary + "\n" + String(localized: "Details: \(message)")
    }
}
