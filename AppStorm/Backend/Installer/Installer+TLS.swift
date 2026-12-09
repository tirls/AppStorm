//
//  Installer+TLS.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

import Foundation
import NIOSSL
import NIOTLS
import Vapor

extension Installer {
    /// Host the install server presents; see LocalCertificateAuthority.
    static let sni = LocalCertificateAuthority.hostname

    /// The CA certificate file that Settings → Install Certificate serves.
    /// Reading it creates the device's CA on first use.
    static var ca: URL {
        do {
            _ = try LocalCertificateAuthority.identity()
        } catch {
            logger.error("local CA unavailable: \(error.localizedDescription)")
        }
        return LocalCertificateAuthority.caFileURL
    }

    static var caURL: URL = .init(fileURLWithPath: "/tmp/")
    static var caInstaller: Installer?

    static func setupTLS() throws -> TLSConfiguration {
        let identity = try LocalCertificateAuthority.identity()
        let certificate = try NIOSSLCertificate(bytes: Array(identity.leafCertificate.utf8), format: .pem)
        let privateKey = try NIOSSLPrivateKey(bytes: Array(identity.leafPrivateKey.utf8), format: .pem)
        return TLSConfiguration.makeServerConfiguration(
            certificateChain: [.certificate(certificate)],
            privateKey: .privateKey(privateKey),
        )
    }
}
