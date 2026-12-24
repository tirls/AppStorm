import Foundation

/// A preview and an OTA or device installer can use one IPA concurrently.
/// Only automatic cleanup is gated by these leases. Manual deletion is explicit.
@MainActor
final class PackageFileUses {
    private var uses: [UUID: UUID] = [:]

    func begin(_ manifest: PackageManifest) -> UUID {
        let token = UUID()
        uses[token] = manifest.id
        return token
    }

    func end(_ token: UUID) {
        uses[token] = nil
    }

    func removeIfEligible(
        _ manifest: PackageManifest, after upgrade: DownloadTarget, keeping: UUID, pending: Bool
    ) throws -> Bool {
        guard manifest.id != keeping, !pending, !uses.values.contains(manifest.id),
              manifest.isEligibleForCleanup(after: upgrade) else { return false }
        try manifest.delete()
        return true
    }
}
