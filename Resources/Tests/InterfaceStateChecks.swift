import Foundation

@main
enum InterfaceStateChecks {
    static func main() {
        var archive = ArchiveContents()
        archive.insert(path: "Payload/Notes.app/Info.plist", kind: .file)
        archive.insert(path: "Payload/Notes.app/Notes", kind: .file)
        archive.insert(path: "Payload/", kind: .directory)
        archive.insert(path: "Payload/Empty/", kind: .directory)
        archive.insert(path: "Payload/Notes.app/Link", kind: .symlink)
        archive.insert(path: "../outside", kind: .file)
        precondition(archive.items(in: "/", matching: "").map(\.name) == ["Payload"])
        precondition(archive.items(in: "/Payload/", matching: "").map(\.name) == ["Notes.app", "Empty"])
        let folder = "/Payload/Notes.app/"
        precondition(archive.items(in: folder, matching: "").map(\.kind) == [.file, .file, .symlink])
        precondition(archive.items(in: folder, matching: "PLIST").map(\.path) == ["Payload/Notes.app/Info.plist"])

        let suite = "AppStormTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = ["searchKey", "recentSearches", "searchResults", "searchRegion"]
        for key in keys { defaults.set("fixture", forKey: key) }
        defaults.set(true, forKey: "unrelated")
        SearchPreference.reset(in: defaults)
        precondition(keys.allSatisfy { defaults.object(forKey: $0) == nil })
        precondition(defaults.bool(forKey: "unrelated"))
        print("Archive browsing and search reset checks passed.")
    }
}
