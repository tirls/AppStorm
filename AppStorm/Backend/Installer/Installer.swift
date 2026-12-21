//
//  Installer.swift
//  AppInstaller
//
//  Created by 秋星桥 on 2024/7/10.
//

import ApplePackage
import Logging
import os
#if canImport(UIKit)
    import UIKit
#endif
import Vapor

@Observable
class Installer: Identifiable, @unchecked Sendable {
    @ObservationIgnored let id: UUID
    @ObservationIgnored let app: Application
    @ObservationIgnored let archive: AppStore.AppPackage
    /// Safe local port range strictly above all WebKit/WHATWG restricted ports
    /// (highest is 10080; previously 4000...8000 included blocked ports such as
    /// 4045, 4190, 5060, 5061, 6000, 6566, 6665-6669, 6697) and below iOS
    /// ephemeral ports (49152+).
    static func randomSafePort() -> Int {
        Int.random(in: 18000 ... 48000)
    }

    @ObservationIgnored let port = Installer.randomSafePort()

    @MainActor private var delivery = PackageDelivery()
    @ObservationIgnored private var onDelivery: (@MainActor @Sendable () -> Void)?
    @ObservationIgnored private var onShutdown: (@MainActor @Sendable () -> Void)?
    @ObservationIgnored private let shuttingDown = OSAllocatedUnfairLock(initialState: false)

    @MainActor var status: PackageDelivery.Status { delivery.status }

    init(
        archive: AppStore.AppPackage, path packagePath: URL,
        onDelivery: @escaping @MainActor @Sendable () -> Void,
        onShutdown: @escaping @MainActor @Sendable () -> Void
    ) async throws {
        self.onDelivery = onDelivery
        let id: UUID = .init()
        self.id = id
        self.archive = archive
        app = try await Self.setupApp(port: port, secured: true)
        logger.info("Installer app setup completed for ID: \(id)")

        app.get("*") { [weak self] req in
            guard let self else { return Response(status: .badGateway) }

            switch req.url.path {
            case "/ping":
                return Response(status: .ok, body: .init(string: "pong"))
            case "/", "/index.html":
                return Response(status: .ok, version: req.version, headers: [
                    "Content-Type": "text/html",
                ], body: .init(string: indexHtml))
            case plistEndpoint.path:
                await MainActor.run { self.delivery.startManifest() }
                logger.info("sending manifest for installer id: \(self.id)")
                return Response(status: .ok, version: req.version, headers: [
                    "Content-Type": "text/xml",
                ], body: .init(data: installManifestData))
            case displayImageSmallEndpoint.path:
                logger.info("sending small display image for installer id: \(self.id)")
                return Response(status: .ok, version: req.version, headers: [
                    "Content-Type": "image/png",
                ], body: .init(data: displayImageSmallData))
            case displayImageLargeEndpoint.path:
                logger.info("sending large display image for installer id: \(self.id)")
                return Response(status: .ok, version: req.version, headers: [
                    "Content-Type": "image/png",
                ], body: .init(data: displayImageLargeData))
            case payloadEndpoint.path:
                return try await streamPackage(packagePath, for: req)
            default:
                // 404
                logger.warning("unknown request path: \(req.url.path) for installer id: \(self.id)")
                return Response(status: .notFound)
            }
        }

        try app.server.start()
        self.onShutdown = onShutdown
        logger.info("installer init at port \(port) for sni \(Self.sni)")
    }

    private func streamPackage(_ url: URL, for request: Request) async throws -> Response {
        do {
            let file = try PackageDelivery.File(url)
            // Vapor selects the response range before the body starts streaming.
            // Keep that selection local to this request, including concurrent retries.
            let selection = OSAllocatedUnfairLock<PackageDelivery.Response?>(initialState: nil)
            let response = try await request.fileio.asyncStreamFile(at: url.path, chunkSize: 64 * 1024) { result in
                guard let payload = selection.withLock({ $0 }) else { return }
                let unchanged = (try? PackageDelivery.File(url)) == file
                await MainActor.run {
                    guard unchanged else {
                        self.delivery.fail(CocoaError(.fileReadCorruptFile))
                        return
                    }
                    if self.delivery.finish(payload, result: result) {
                        self.onDelivery?()
                        logger.info("package sent for installer id: \(self.id)")
                    } else if case .failure = result {
                        logger.error("payload transfer failed for installer id: \(self.id)")
                    }
                }
            }
            guard request.method == .GET, response.status == .ok || response.status == .partialContent else {
                return response
            }
            let range: (Int, Int, Int)?
            if let header = response.headers.contentRange, header.unit == .bytes,
               case let .withinWithLimit(start, end, total) = header.range {
                range = (start, end, total)
            } else {
                range = nil
            }
            let payload = PackageDelivery.Response(
                file: file, status: Int(response.status.code), count: response.body.count, contentRange: range,
            )
            selection.withLock { $0 = payload }
            await MainActor.run { self.delivery.startPayload() }
            return response
        } catch {
            await MainActor.run { self.delivery.fail(error) }
            throw error
        }
    }

    /// avoid misleading name, default parm Installer.ca is not used
    init(certificateAtPath: String) async throws {
        precondition(Installer.caInstaller == nil)

        let id: UUID = .init()
        self.id = id
        archive = .init(software: .init(
            id: .random(),
            bundleID: "",
            name: "",
            version: "",
            artistName: "",
            sellerName: "",
            description: "",
            averageUserRating: 0,
            userRatingCount: 0,
            artworkUrl: "",
            screenshotUrls: [],
            minimumOsVersion: "",
            releaseDate: "",
            formattedPrice: "",
            primaryGenreName: "",
        ))

        app = try await Self.setupApp(port: port, secured: false)

        app.get("*") { req in
            try await req.fileio.asyncStreamFile(
                at: certificateAtPath,
                chunkSize: 64 * 1024,
            )
        }

        var comps = URLComponents()
        comps.scheme = "http"
        // The server listens on IPv4 loopback only; "localhost" may try ::1 first.
        comps.host = "127.0.0.1"
        comps.port = port
        comps.path = "/ca.crt"
        let url = comps.url!
        Installer.caURL = url

        try app.server.start()

        Installer.caInstaller = self
    }

    deinit {
        destroy()
    }

    func destroy() {
        let first = shuttingDown.withLock { closing in
            guard !closing else { return false }
            closing = true
            return true
        }
        guard first else { return }
        logger.info("destroying installer id: \(id)")
        // Retain the app through shutdown, without resurrecting an installer
        // from deinit. The package remains in use until the server has stopped.
        Task.detached { [app, onShutdown] in
            if !app.didShutdown {
                await app.server.shutdown()
                try? await app.asyncShutdown()
            }
            await onShutdown?()
        }
    }
}
