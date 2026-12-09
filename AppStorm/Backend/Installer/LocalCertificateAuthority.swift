//
//  LocalCertificateAuthority.swift
//  AppStorm
//
//  The TLS identity of the on-device install server. iOS installs an app from
//  an itms-services manifest only over HTTPS with a trusted certificate, so
//  App Storm serves https://localhost.tirls.cn:<port> (public DNS points that
//  name to 127.0.0.1) with a certificate from a CA the user trusts once.
//
//  The CA is created on this device the first time it is needed. Its private
//  key never leaves this device's keychain (not synced, not backed up), and a
//  name constraint limits it to `hostname`, so even a leaked key could not
//  vouch for any other site. The server certificate is re-issued from the same
//  CA before it expires, so the user installs and trusts the CA only once.
//

import CryptoKit
import Foundation
import KeychainAccess
import SwiftASN1
import X509

enum LocalCertificateAuthority {
    /// Host name of the install server; its public A record must be 127.0.0.1.
    static let hostname = "localhost.tirls.cn"

    struct Identity: Codable, Equatable {
        var hostname: String
        var caName: String
        var caCertificate: String // PEM
        var caPrivateKey: String // PEM (PKCS #8)
        var caNotAfter: Date
        var leafCertificate: String // PEM
        var leafPrivateKey: String // PEM (PKCS #8)
        var leafNotAfter: Date
    }

    private static let caLifetime: TimeInterval = 10 * 365 * 24 * 3600
    /// Well under iOS's 825-day limit for certificates from user-trusted CAs.
    private static let leafLifetime: TimeInterval = 365 * 24 * 3600
    private static let renewalMargin: TimeInterval = 30 * 24 * 3600
    /// Tolerates a device clock that runs slightly behind.
    private static let backdate: TimeInterval = 24 * 3600

    private static let keychain = Keychain(service: "io.github.tirls.AppStorm.LocalCertificateAuthority")
        .accessibility(.afterFirstUnlockThisDeviceOnly)
    private static let keychainKey = "identity"

    private static let lock = NSLock()
    private static var cached: Identity?

    /// The CA certificate as a PEM file, served by Settings → Install Certificate.
    static var caFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base
            .appendingPathComponent("Installer", isDirectory: true)
            .appendingPathComponent("AppStorm-Local-CA.pem")
    }

    /// The CA's display name, as it appears in iOS Certificate Trust Settings.
    static var caName: String? {
        try? identity().caName
    }

    /// Loads the identity, creating the CA on first use and renewing the server
    /// certificate when it is close to expiry. Also keeps the CA file current.
    static func identity() throws -> Identity {
        lock.lock()
        defer { lock.unlock() }

        let soon = Date().addingTimeInterval(renewalMargin)
        if let cached, cached.leafNotAfter > soon {
            return cached
        }

        let stored = loadStored()
        var identity: Identity
        if let stored, stored.hostname == hostname, stored.caNotAfter > soon {
            identity = stored
            if identity.leafNotAfter <= soon {
                identity = try issueServerCertificate(for: identity)
                logger.info("local CA: renewed the install server certificate")
            }
        } else {
            identity = try makeAuthority()
            logger.info("local CA: created \(identity.caName)")
        }

        if identity != stored {
            let data = try JSONEncoder().encode(identity)
            try keychain.set(String(decoding: data, as: UTF8.self), key: keychainKey)
        }
        try writeCAFile(identity)
        cached = identity
        return identity
    }

    // MARK: - Storage

    private static func loadStored() -> Identity? {
        guard let text = try? keychain.getString(keychainKey) else { return nil }
        return try? JSONDecoder().decode(Identity.self, from: Data(text.utf8))
    }

    private static func writeCAFile(_ identity: Identity) throws {
        let url = caFileURL
        let data = Data(identity.caCertificate.utf8)
        if (try? Data(contentsOf: url)) == data { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Issuing

    private static func makeAuthority() throws -> Identity {
        let key = P256.Signing.PrivateKey()
        let publicKey = Certificate.PublicKey(key.publicKey)
        let now = Date()
        let notAfter = now.addingTimeInterval(caLifetime)

        // Date and time, so a CA re-created on the same day (for example after
        // the install server's host name changed) is told apart from the old one.
        let stampFormatter = DateFormatter()
        stampFormatter.locale = Locale(identifier: "en_US_POSIX")
        stampFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        let caName = "App Storm Local CA \(stampFormatter.string(from: now))"
        let name = try DistinguishedName {
            CommonName(caName)
            OrganizationName("App Storm")
        }

        let certificate = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: publicKey,
            notValidBefore: now.addingTimeInterval(-backdate),
            notValidAfter: notAfter,
            issuer: name,
            subject: name,
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.isCertificateAuthority(maxPathLength: 0))
                Critical(KeyUsage(keyCertSign: true, cRLSign: true))
                SubjectKeyIdentifier(hash: publicKey)
                Critical(NameConstraints(permittedDNSDomains: [hostname]))
            },
            issuerPrivateKey: Certificate.PrivateKey(key)
        )

        let authority = try Identity(
            hostname: hostname,
            caName: caName,
            caCertificate: certificate.serializeAsPEM().pemString,
            caPrivateKey: key.pemRepresentation,
            caNotAfter: notAfter,
            leafCertificate: "",
            leafPrivateKey: "",
            leafNotAfter: .distantPast
        )
        return try issueServerCertificate(for: authority)
    }

    private static func issueServerCertificate(for authority: Identity) throws -> Identity {
        let caKey = try P256.Signing.PrivateKey(pemRepresentation: authority.caPrivateKey)
        let caCertificate = try Certificate(pemEncoded: authority.caCertificate)

        let key = P256.Signing.PrivateKey()
        let publicKey = Certificate.PublicKey(key.publicKey)
        let now = Date()
        let notAfter = min(now.addingTimeInterval(leafLifetime), authority.caNotAfter)

        let subject = try DistinguishedName {
            CommonName(authority.hostname)
            OrganizationName("App Storm")
        }
        let authorityKeyID = SubjectKeyIdentifier(hash: caCertificate.publicKey).keyIdentifier

        let certificate = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: publicKey,
            notValidBefore: now.addingTimeInterval(-backdate),
            notValidAfter: notAfter,
            issuer: caCertificate.subject,
            subject: subject,
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try ExtendedKeyUsage([.serverAuth])
                SubjectAlternativeNames([.dnsName(authority.hostname)])
                SubjectKeyIdentifier(hash: publicKey)
                AuthorityKeyIdentifier(keyIdentifier: authorityKeyID)
            },
            issuerPrivateKey: Certificate.PrivateKey(caKey)
        )

        var identity = authority
        identity.leafCertificate = try certificate.serializeAsPEM().pemString
        identity.leafPrivateKey = key.pemRepresentation
        identity.leafNotAfter = notAfter
        return identity
    }
}
