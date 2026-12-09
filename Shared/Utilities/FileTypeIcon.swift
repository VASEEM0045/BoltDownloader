import SwiftUI

public enum BoltFileCategory: String, CaseIterable, Identifiable, Codable {
    case video = "Videos"
    case music = "Music"
    case apps = "Apps & Packages"
    case archives = "Archives"
    case diskImages = "Disk Images"
    case documents = "Documents"
    case images = "Images"
    case torrents = "Torrents"
    case other = "Other"

    public var id: String { rawValue }
}

public struct FileTypeDescriptor {
    public let category: BoltFileCategory
    public let systemImage: String
    public let tint: Color
    public let extLabel: String
}

public enum FileTypeHelper {
    private static let videoExts: Set<String> = ["mp4", "mkv", "mov", "avi", "webm", "m4v", "flv", "wmv", "ts", "3gp", "mpg", "mpeg"]
    private static let musicExts: Set<String> = ["mp3", "flac", "wav", "aac", "m4a", "ogg", "opus", "alac", "wma", "aiff"]
    private static let appExts: Set<String> = ["ipa", "tipa", "apk", "apks", "xapk", "deb", "appimage"]
    private static let archiveExts: Set<String> = ["zip", "rar", "7z", "tar", "gz", "bz2", "xz", "zst", "tgz", "tbz2"]
    private static let diskExts: Set<String> = ["iso", "img", "dmg", "pkg", "exe", "msi", "vhd", "vmdk"]
    private static let docExts: Set<String> = ["pdf", "doc", "docx", "txt", "md", "rtf", "csv", "xls", "xlsx", "ppt", "pptx", "epub"]
    private static let imageExts: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "svg", "bmp", "tiff", "raw"]

    public static func describe(filename: String, isTorrent: Bool = false) -> FileTypeDescriptor {
        let ext = (filename as NSString).pathExtension.lowercased()
        let label = ext.isEmpty ? (isTorrent ? "TORRENT" : "FILE") : ext.uppercased()

        if isTorrent || ext == "torrent" {
            return FileTypeDescriptor(
                category: .torrents,
                systemImage: "point.3.connected.trianglepath.dotted",
                tint: Color(hex: 0x10B981),
                extLabel: label
            )
        }
        if videoExts.contains(ext) {
            return FileTypeDescriptor(category: .video, systemImage: "film.fill", tint: Color(hex: 0xA855F7), extLabel: label)
        }
        if musicExts.contains(ext) {
            return FileTypeDescriptor(category: .music, systemImage: "music.note", tint: Color(hex: 0xEC4899), extLabel: label)
        }
        if ext == "ipa" || ext == "tipa" || ext == "deb" {
            return FileTypeDescriptor(category: .apps, systemImage: "app.badge.fill", tint: Color(hex: 0x0EA5E9), extLabel: label)
        }
        if ext == "apk" || ext == "apks" || ext == "xapk" {
            return FileTypeDescriptor(category: .apps, systemImage: "cube.box.fill", tint: Color(hex: 0x22C55E), extLabel: label)
        }
        if appExts.contains(ext) {
            return FileTypeDescriptor(category: .apps, systemImage: "shippingbox.fill", tint: Color(hex: 0x3B82F6), extLabel: label)
        }
        if archiveExts.contains(ext) {
            return FileTypeDescriptor(category: .archives, systemImage: "doc.zipper", tint: Color(hex: 0xF97316), extLabel: label)
        }
        if diskExts.contains(ext) {
            return FileTypeDescriptor(category: .diskImages, systemImage: "opticaldisc.fill", tint: Color(hex: 0x14B8A6), extLabel: label)
        }
        if docExts.contains(ext) {
            return FileTypeDescriptor(category: .documents, systemImage: "doc.text.fill", tint: Color(hex: 0xF59E0B), extLabel: label)
        }
        if imageExts.contains(ext) {
            return FileTypeDescriptor(category: .images, systemImage: "photo.fill", tint: Color(hex: 0x06B6D4), extLabel: label)
        }
        return FileTypeDescriptor(category: .other, systemImage: "doc.fill", tint: Color(hex: 0x94A3B8), extLabel: label)
    }

    public static func timeBucket(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if let weekAgo = cal.date(byAdding: .day, value: -7, to: Date()), date >= weekAgo {
            return "This Week"
        }
        return "Earlier"
    }

    public static func formatDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "--:--" }
        let total = Int(seconds.rounded())
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}
