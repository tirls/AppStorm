import Foundation

/// A ZIP may omit directory entries. Build a shared listing for all levels
/// while keeping each file's original archive path for extraction.
struct ArchiveContents {
    struct Item: Identifiable, Hashable {
        enum Kind: Hashable { case directory, file, symlink }

        let name: String
        let path: String
        let kind: Kind

        var id: String { path }
    }

    private var children: [String: [Item]] = [:]
    private var paths = Set<String>()

    mutating func insert(path: String, kind: Item.Kind) {
        let parts = path.split(separator: "/").filter { $0 != "." }
        guard !parts.contains("..") else { return }
        var parent = "/"
        for (index, part) in parts.enumerated() {
            let type: Item.Kind = index == parts.count - 1 ? kind : .directory
            let child = parent + part + (type == .directory ? "/" : "")
            if paths.insert(child).inserted {
                let item = Item(name: String(part), path: type == .directory ? child : path, kind: type)
                children[parent, default: []].append(item)
            }
            parent = child
        }
    }

    func items(in directory: String, matching search: String) -> [Item] {
        let items = children[directory] ?? []
        guard !search.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
}
