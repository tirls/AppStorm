import Foundation

@main
@MainActor
struct CatalogChecks {
    static let now = Date(timeIntervalSince1970: 20000)
    static let earlier = Date(timeIntervalSince1970: 15000)
    static let saved = CatalogRelease(version: "1.5", externalVersionID: "100")

    static func entry(_ id: Int64, region: String = "US", platform: String = "iPhone") -> CatalogEntry {
        CatalogEntry(
            target: CatalogTarget(bundleID: "app.\(id)", appID: id, region: region, platform: platform),
            latest: saved, checkedAt: earlier
        )
    }

    static func main() async throws {
        let catalog = UpdateCatalog(now: { now })
        let invalid = [
            "not JSON", "{}", #"{"results":[]}"#, #"{"results":{"42":{"offers":[]}}}"#,
            #"{"results":{"42":{"offers":[{"version":{"display":"2","externalId":true}}]}}}"#,
            #"{"results":{"42":{"offers":[{"version":{"display":false,"externalId":101}}]}}}"#,
        ]
        for body in invalid {
            var app = entry(42)
            await catalog.check([app]) { _ in Data(body.utf8) } receive: { app = $0[0] }
            precondition(app.latest == saved && app.checkedAt == earlier && app.failedAt == now)
        }

        var omitted = entry(42)
        await catalog.check([omitted]) { _ in Data(#"{"results":{}}"#.utf8) } receive: { omitted = $0[0] }
        precondition(omitted.latest == nil && omitted.checkedAt == now && omitted.failedAt == nil)

        let mixed = Data(#"""
        {"results":{
          "42":{"bundleId":"app.42","offers":[{"version":{"externalId":99}},{"version":{"display":"2.0"},"buyParams":"price=0&appExtVrsId=101"}],"whatsNew":"  New!  "},
          "43":{"offers":[{"version":{"externalId":"invalid","display":"3.0"}}]},
          "44":{"bundleId":"another.app","offers":[{"version":{"externalId":102,"display":"2.0"}}]}
        }}
        """#.utf8)
        let pinned = try StoreDownloadProtocol.catalogVersion(mixed, appID: 42)
        precondition(pinned.externalVersionID == "99" && pinned.bundleID == "app.42")
        var items = [CatalogEntry]()
        await catalog.check([entry(42), entry(43), entry(44)]) { _ in mixed } receive: { items += $0 }
        let good = items.first { $0.target.appID == 42 }!
        precondition(good.latest == CatalogRelease(version: "2.0", externalVersionID: "101", releaseNotes: "New!"))
        precondition(good.failedAt == nil && good.checkedAt == now)
        precondition(items.filter { $0.latest == saved && $0.failedAt == now }.count == 2)

        let batch = (1...51).map { entry(Int64($0)) } + [entry(52, region: "CA"), entry(53, platform: "AppleTV")]
        var committed = [CatalogEntry]()
        await catalog.check(batch) { group in
            if group.region == "CA" { throw URLError(.notConnectedToInternet) }
            if group.appIDs.contains(51) {
                precondition(committed.filter { $0.latest?.version == "2" }.count >= 50)
                throw URLError(.timedOut)
            }
            let rows = Dictionary(uniqueKeysWithValues: group.appIDs.map {
                (String($0), ["offers": [["version": ["externalId": "107", "display": "2"]]]])
            })
            return try JSONSerialization.data(withJSONObject: ["results": rows])
        } receive: { committed += $0 }
        precondition(committed.count == 53)
        precondition(committed.filter { $0.latest?.version == "2" }.count == 51)
        precondition(committed.filter { $0.latest == saved && $0.checkedAt == earlier }.count == 2)

        var latest = [CatalogEntry]()
        await catalog.check([entry(42)]) { _ in
            await catalog.check([entry(42)]) { _ in mixed } receive: { latest += $0 }
            return Data(#"{"results":{}}"#.utf8)
        } receive: { latest += $0 }
        precondition(latest.count == 1 && latest.first?.latest?.externalVersionID == "101",
                     "A late response cleared a newer update")

        var remaining = [CatalogEntry]()
        await catalog.check([entry(42), entry(43)]) { _ in
            catalog.invalidate(bundleID: "app.42")
            return mixed
        } receive: { remaining += $0 }
        precondition(remaining.map { $0.target.appID } == [43])

        let phone = entry(42)
        precondition(phone.cached(for: entry(42, region: "CA").target) == nil)
        precondition(phone.cached(for: entry(42, platform: "iPad").target) == nil)
        precondition(phone.cached(for: phone.target)?.latest == saved)

        precondition(!good.needsCheck(at: now.addingTimeInterval(3599)))
        precondition(good.needsCheck(at: now.addingTimeInterval(3600)))
        var stale = good
        await catalog.check([good]) { _ in throw URLError(.timedOut) } receive: { stale = $0[0] }
        precondition(stale.needsCheck(at: now.addingTimeInterval(5)))
        precondition(stale.checkedAt == now && stale.failedAt == now)
        precondition(good.ignores("101") && !good.ignores("100"))
        precondition(!omitted.ignores(nil))
        print("Catalog update checks passed.")
    }
}
