import Foundation

public enum StorageExportError: LocalizedError {
    case missingDestinationBookmark
    case bookmarkAccessDenied
    case sourceMissing

    public var errorDescription: String? {
        switch self {
        case .missingDestinationBookmark:
            return "Select a destination folder (USB-C drive or Files) in Settings or the export sheet."
        case .bookmarkAccessDenied:
            return "Could not access the security-scoped USB/Files destination."
        case .sourceMissing:
            return "The local staged file could not be found."
        }
    }
}

public enum StoragePaths {
    public static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    public static var vaultDirectory: URL {
        let url = documentsDirectory.appendingPathComponent("Vault", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static var torrentsDirectory: URL {
        let url = documentsDirectory.appendingPathComponent("Torrents", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static var resumeDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("BoltResume", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static var stagingDirectory: URL {
        let url = documentsDirectory.appendingPathComponent("Chunks", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static func migrateLegacyStagingIfNeeded() {
        let fm = FileManager.default
        let legacy = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("APFSStaging", isDirectory: true)
        guard fm.fileExists(atPath: legacy.path),
              let entries = try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil) else {
            return
        }
        let destRoot = stagingDirectory
        for src in entries {
            let dst = destRoot.appendingPathComponent(src.lastPathComponent)
            if !fm.fileExists(atPath: dst.path) {
                try? fm.moveItem(at: src, to: dst)
            }
        }
        try? fm.removeItem(at: legacy)
    }

    public static func vaultURL(for relativePath: String) -> URL {
        vaultDirectory.appendingPathComponent(relativePath)
    }

    public static func sanitizedFilename(_ raw: String, fallback: String = "download.bin") -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : cleaned
    }

    public static func uniqueVaultRelativePath(for preferredName: String) -> String {
        let safe = sanitizedFilename(preferredName)
        let ns = safe as NSString
        let stem = ns.deletingPathExtension
        let ext = ns.pathExtension
        var candidate = safe
        var counter = 2
        while FileManager.default.fileExists(atPath: vaultURL(for: candidate).path) {
            candidate = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            counter += 1
        }
        return candidate
    }
}

public enum StorageExporter {
    private static let sequentialWriteSize = 4 * 1024 * 1024 // 4 MiB sequential USB-C blocks

    /// Streams an APFS-staged file in sequential 4 MiB blocks to a security-scoped USB-C or Files folder.
    public static func exportSequential4MiB(
        sourceURL: URL,
        destinationFolderBookmark: Data,
        destinationFilename: String,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> String {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw StorageExportError.sourceMissing
        }

        var isStale = false
        let folderURL = try URL(
            resolvingBookmarkData: destinationFolderBookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )

        guard folderURL.startAccessingSecurityScopedResource() else {
            throw StorageExportError.bookmarkAccessDenied
        }
        defer { folderURL.stopAccessingSecurityScopedResource() }

        let targetName = StoragePaths.sanitizedFilename(destinationFilename)
        let targetURL = folderURL.appendingPathComponent(targetName)

        try await Task.detached(priority: .userInitiated) {
            let attrs = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
            let totalBytes = max(1, (attrs[.size] as? NSNumber)?.int64Value ?? 1)

            if FileManager.default.fileExists(atPath: targetURL.path) {
                try FileManager.default.removeItem(at: targetURL)
            }
            FileManager.default.createFile(atPath: targetURL.path, contents: nil)

            let reader = try FileHandle(forReadingFrom: sourceURL)
            let writer = try FileHandle(forWritingTo: targetURL)
            defer {
                try? reader.close()
                try? writer.close()
            }

            var written: Int64 = 0
            while true {
                let chunk = try autoreleasepool { () -> Data? in
                    try reader.read(upToCount: sequentialWriteSize)
                }
                guard let chunk, !chunk.isEmpty else { break }
                try writer.write(contentsOf: chunk)
                written += Int64(chunk.count)
                progress(min(1.0, Double(written) / Double(totalBytes)))
            }
            try writer.synchronize()
        }.value

        return folderURL.lastPathComponent
    }
}
