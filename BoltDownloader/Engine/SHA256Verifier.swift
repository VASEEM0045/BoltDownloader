import CryptoKit
import Foundation

public enum SHA256Verifier {
    private static let chunkSize = 1_048_576 // 1 MiB constant-memory buffer

    /// Computes SHA-256 hex digest of a file using constant 1 MiB streaming reads.
    public static func computeSHA256(for fileURL: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }

            var hasher = SHA256()
            while true {
                let data = try autoreleasepool { () -> Data? in
                    let chunk = try handle.read(upToCount: chunkSize)
                    return chunk
                }
                guard let data, !data.isEmpty else { break }
                hasher.update(data: data)
            }
            let digest = hasher.finalize()
            return digest.map { String(format: "%02x", $0) }.joined()
        }.value
    }

    /// Computes a lightweight boundary digest (first 256 KB + last 256 KB + size) for O(1) fast-resume spot checks.
    public static func computeBoundarySignature(for fileURL: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer { try? handle.close() }

        let window = 262_144 // 256 KiB
        var hasher = SHA256()
        var sizeLE = size.littleEndian
        hasher.update(data: Data(bytes: &sizeLE, count: MemoryLayout<Int64>.size))

        if let head = try? handle.read(upToCount: window) {
            hasher.update(data: head)
        }
        if size > Int64(window) {
            let tailOffset = UInt64(max(0, size - Int64(window)))
            try? handle.seek(toOffset: tailOffset)
            if let tail = try? handle.read(upToCount: window) {
                hasher.update(data: tail)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Extracts a 64-character lowercase SHA-256 hex string from pasted text or companion `.sha256` file contents.
    public static func extractHexDigest(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pattern = #"\b([A-Fa-f0-9]{64})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let range = Range(match.range(at: 1), in: trimmed) else {
            return nil
        }
        return String(trimmed[range]).lowercased()
    }

    public static func normalize(_ hex: String?) -> String? {
        guard let hex else { return nil }
        return extractHexDigest(from: hex)
    }
}
