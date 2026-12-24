import Foundation

/// State for one OTA installation attempt. Only describes what the server sent.
struct PackageDelivery {
    enum Status {
        case ready
        case sendingManifest
        case sendingPayload
        case failed(Error)
        case sent
    }

    /// Include the inode to distinguish atomic replacements with identical lengths and dates.
    struct File: Equatable {
        let size: Int
        private let volume: UInt64
        private let inode: UInt64
        private let modified: Date

        init(_ url: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let volume = attributes[.systemNumber] as? NSNumber,
                  let inode = attributes[.systemFileNumber] as? NSNumber,
                  let size = attributes[.size] as? NSNumber,
                  let modified = attributes[.modificationDate] as? Date
            else { throw CocoaError(.fileReadUnknown) }
            self.size = size.intValue
            self.inode = inode.uint64Value
            self.volume = volume.uint64Value
            self.modified = modified
        }
    }

    struct Response {
        let file: File
        let bytes: Range<Int>?

        init(file: File, status: Int, count: Int, contentRange: (start: Int, end: Int, total: Int)? = nil) {
            self.file = file
            let size = file.size
            switch status {
            case 200 where count == size && contentRange == nil:
                bytes = 0 ..< size
            case 206:
                guard let range = contentRange, range.total == size,
                      range.start >= 0, range.start <= range.end, range.end < size,
                      range.end - range.start + 1 == count
                else {
                    bytes = nil
                    return
                }
                bytes = range.start ..< (range.end + 1)
            default:
                bytes = nil
            }
        }
    }

    private(set) var status: Status = .ready
    private var file: File?
    private var sent = IndexSet()

    mutating func startManifest() {
        if case .ready = status { status = .sendingManifest }
    }

    mutating func startPayload() {
        if case .sent = status { return }
        status = .sendingPayload
    }

    mutating func fail(_ error: Error) {
        if case .sent = status { return }
        status = .failed(error)
    }

    /// Returns true only on the transition to whole-package delivery.
    mutating func finish(_ response: Response, result: Result<Void, Error>) -> Bool {
        if case .sent = status { return false }
        if case let .failure(error) = result {
            fail(error)
            return false
        }
        guard let bytes = response.bytes, response.file.size > 0 else { return false }
        if file != response.file {
            sent = IndexSet()
            file = response.file
        }
        sent.insert(integersIn: bytes)
        guard sent.contains(integersIn: 0 ..< response.file.size) else { return false }
        status = .sent
        return true
    }
}
