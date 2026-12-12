import AVFoundation
import CommonCrypto
import CoreMedia
import Foundation

public struct HLSProgressSnapshot: Sendable {
    public let totalSegments: Int
    public let completedSegments: Int
    public let totalBytesDownloaded: Int64
    public let estimatedTotalBytes: Int64
    public let bytesPerSec: Double
    public let statusText: String
}

public enum HLSError: LocalizedError {
    case invalidURL
    case emptyPlaylist
    case cancelled
    case conversionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid HLS stream URL."
        case .emptyPlaylist: return "The HLS playlist contained no playable segments."
        case .cancelled: return "Download paused."
        case .conversionFailed(let msg): return "MP4 conversion failed: \(msg)"
        }
    }
}

private struct HLSSegment {
    let index: Int
    let url: URL
    let duration: Double
    let keyURI: URL?
    let ivData: Data?
}

public actor HLSDownloadAndMP4Job {
    public let id: UUID
    private let playlistURL: URL
    private let referrerURL: String?
    private let userAgent: String
    private let cookieHeader: String?
    private var suggestedTitle: String
    private var isCancelled = false

    private let workDir: URL
    private let session: URLSession

    public init(id: UUID, url: URL, suggestedTitle: String, referrerURL: String? = nil, userAgent: String? = nil, cookieHeader: String? = nil) {
        self.id = id
        self.playlistURL = url
        self.suggestedTitle = suggestedTitle
        self.referrerURL = referrerURL
        self.userAgent = userAgent ?? BrowserUserAgentPreset.chromeIOS.userAgentString
        self.cookieHeader = cookieHeader
        self.workDir = StoragePaths.stagingDirectory.appendingPathComponent("hls_\(id.uuidString)", isDirectory: true)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = true
        cfg.allowsCellularAccess = true
        cfg.allowsExpensiveNetworkAccess = true
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 7200
        self.session = URLSession(configuration: cfg)
    }

    public func cancel() {
        isCancelled = true
        session.invalidateAndCancel()
    }

    /// Removes temporary HLS chunks (`seg_*.bin`) and `combined_fmp4.mp4` staging folder.
    public func purgeTemporaryChunks() {
        try? FileManager.default.removeItem(at: workDir)
    }

    public func run(
        onProgress: @escaping @Sendable (HLSProgressSnapshot) async -> Void
    ) async throws -> (outputURL: URL, finalFilename: String, totalBytes: Int64) {
        isCancelled = false
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        var shouldCleanupWorkDir = false
        defer {
            if shouldCleanupWorkDir {
                try? FileManager.default.removeItem(at: workDir)
            }
        }

        await onProgress(HLSProgressSnapshot(
            totalSegments: 0, completedSegments: 0, totalBytesDownloaded: 0,
            estimatedTotalBytes: 0, bytesPerSec: 0, statusText: "Parsing HLS playlist..."
        ))

        let (mediaPlaylistURL, playlistText) = try await resolveMediaPlaylist(from: playlistURL)
        let (initMapURL, segments) = parseMediaPlaylist(text: playlistText, baseURL: mediaPlaylistURL)
        guard !segments.isEmpty else {
            throw HLSError.emptyPlaylist
        }

        var initMapData: Data?
        if let initMapURL {
            initMapData = try? await fetchData(url: initMapURL)
        }

        // Cache AES-128 keys if encrypted
        var keyCache: [URL: Data] = [:]
        for seg in segments {
            if let kURL = seg.keyURI, keyCache[kURL] == nil {
                if let kData = try? await fetchData(url: kURL), kData.count == 16 {
                    keyCache[kURL] = kData
                }
            }
        }

        let totalSegs = segments.count
        var completedCount = 0
        var downloadedBytes: Int64 = 0
        var windowBytes: Int64 = 0
        var lastSample = Date()
        var currentSpeed: Double = 0

        // Download segments concurrently (4 workers)
        let segmentURLs = (0..<totalSegs).map { idx in
            workDir.appendingPathComponent(String(format: "seg_%05d.bin", idx))
        }

        try await withThrowingTaskGroup(of: Int.self) { group in
            var nextIndex = 0
            let maxWorkers = min(4, totalSegs)

            func enqueueNext() {
                guard !isCancelled, nextIndex < totalSegs else { return }
                let idx = nextIndex
                nextIndex += 1
                let seg = segments[idx]
                let destURL = segmentURLs[idx]
                let cachedKey = seg.keyURI.flatMap { keyCache[$0] }
                group.addTask {
                    if FileManager.default.fileExists(atPath: destURL.path),
                       let attrs = try? FileManager.default.attributesOfItem(atPath: destURL.path),
                       let existingSize = (attrs[.size] as? NSNumber)?.int64Value, existingSize > 0 {
                        return idx
                    }
                    var data = try await self.fetchData(url: seg.url)
                    if let keyData = cachedKey {
                        let iv = seg.ivData ?? Self.defaultIV(sequence: idx)
                        if let decrypted = Self.decryptAES128CBC(data: data, key: keyData, iv: iv) {
                            data = decrypted
                        }
                    }
                    try data.write(to: destURL, options: .atomic)
                    return idx
                }
            }

            for _ in 0..<maxWorkers { enqueueNext() }

            while let doneIdx = try await group.next() {
                if isCancelled { throw HLSError.cancelled }
                completedCount += 1
                let segSize = ((try? FileManager.default.attributesOfItem(atPath: segmentURLs[doneIdx].path)[.size] as? NSNumber)?.int64Value) ?? 0
                downloadedBytes += segSize
                windowBytes += segSize

                let now = Date()
                let dt = now.timeIntervalSince(lastSample)
                if dt >= 0.35 || completedCount == totalSegs {
                    currentSpeed = Double(windowBytes) / max(0.1, dt)
                    windowBytes = 0
                    lastSample = now
                    let avgPerSeg = completedCount > 0 ? (downloadedBytes / Int64(completedCount)) : 0
                    let estTotal = avgPerSeg * Int64(totalSegs)
                    await onProgress(HLSProgressSnapshot(
                        totalSegments: totalSegs,
                        completedSegments: completedCount,
                        totalBytesDownloaded: downloadedBytes,
                        estimatedTotalBytes: max(downloadedBytes, estTotal),
                        bytesPerSec: currentSpeed,
                        statusText: "Downloading HLS \(completedCount)/\(totalSegs)"
                    ))
                }
                enqueueNext()
            }
        }

        if isCancelled { throw HLSError.cancelled }

        // Save crash-recovery marker so if iOS terminates the process, conversion auto-resumes on launch without re-downloading chunks
        let metaURL = workDir.appendingPathComponent("hls_meta.json")
        try? JSONEncoder().encode(["segmentsDownloaded": true]).write(to: metaURL, options: .atomic)

        await onProgress(HLSProgressSnapshot(
            totalSegments: totalSegs,
            completedSegments: totalSegs,
            totalBytesDownloaded: downloadedBytes,
            estimatedTotalBytes: downloadedBytes,
            bytesPerSec: 0,
            statusText: "Converting to MP4 (0%)..."
        ))

        let baseStem = ((suggestedTitle as NSString).deletingPathExtension).isEmpty ? "video" : (suggestedTitle as NSString).deletingPathExtension
        let mp4Name = StoragePaths.sanitizedFilename("\(baseStem).mp4", fallback: "video.mp4")
        let outputMP4URL = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).mp4")
        try? FileManager.default.removeItem(at: outputMP4URL)

        if let initMapData {
            // Fragmented MP4 (fMP4) stream -> stream-concatenate init + m4s inside autoreleasepool and passthrough via AVAssetExportSession
            let rawFMP4 = workDir.appendingPathComponent("combined_fmp4.mp4")
            try? FileManager.default.removeItem(at: rawFMP4)
            FileManager.default.createFile(atPath: rawFMP4.path, contents: nil)
            let writer = try FileHandle(forWritingTo: rawFMP4)
            try writer.write(contentsOf: initMapData)
            for (segIdx, segURL) in segmentURLs.enumerated() {
                if isCancelled {
                    try? writer.close()
                    throw HLSError.cancelled
                }
                try autoreleasepool {
                    let d = try Data(contentsOf: segURL, options: .mappedIfSafe)
                    try writer.write(contentsOf: d)
                }
                if segIdx % 10 == 0 || segIdx == totalSegs - 1 {
                    let pct = Int((Double(segIdx + 1) / Double(max(1, totalSegs))) * 50.0)
                    await onProgress(HLSProgressSnapshot(
                        totalSegments: totalSegs,
                        completedSegments: totalSegs,
                        totalBytesDownloaded: downloadedBytes,
                        estimatedTotalBytes: downloadedBytes,
                        bytesPerSec: 0,
                        statusText: "Converting to MP4 (\(pct)%)..."
                    ))
                }
            }
            try writer.close()

            shouldCleanupWorkDir = true
            if await exportFMP4Passthrough(source: rawFMP4, destination: outputMP4URL) {
                try? FileManager.default.removeItem(at: rawFMP4)
                try? FileManager.default.removeItem(at: workDir)
                let finalSize = ((try? FileManager.default.attributesOfItem(atPath: outputMP4URL.path)[.size] as? NSNumber)?.int64Value) ?? downloadedBytes
                return (outputMP4URL, mp4Name, finalSize)
            }
            try FileManager.default.moveItem(at: rawFMP4, to: outputMP4URL)
            try? FileManager.default.removeItem(at: workDir)
            let finalSize = ((try? FileManager.default.attributesOfItem(atPath: outputMP4URL.path)[.size] as? NSNumber)?.int64Value) ?? downloadedBytes
            return (outputMP4URL, mp4Name, finalSize)
        }

        // MPEG-TS (.ts) -> Low-Memory Streaming MP4 Remuxer (zero re-encoding, ~8 MB peak RAM)
        do {
            try await MPEGTSRemuxer.remuxSegmentsToMP4(
                segmentURLs: segmentURLs,
                outputMP4URL: outputMP4URL,
                isCancelled: { [weak self] in
                    guard let self else { return true }
                    return await self.isCancelled
                },
                onConversionProgress: { pct in
                    await onProgress(HLSProgressSnapshot(
                        totalSegments: totalSegs,
                        completedSegments: totalSegs,
                        totalBytesDownloaded: downloadedBytes,
                        estimatedTotalBytes: downloadedBytes,
                        bytesPerSec: 0,
                        statusText: "Converting to MP4 (\(Int(pct * 100))%)..."
                    ))
                }
            )
            shouldCleanupWorkDir = true
            try? FileManager.default.removeItem(at: workDir)
            let finalSize = ((try? FileManager.default.attributesOfItem(atPath: outputMP4URL.path)[.size] as? NSNumber)?.int64Value) ?? downloadedBytes
            return (outputMP4URL, mp4Name, finalSize)
        } catch HLSError.cancelled {
            throw HLSError.cancelled
        } catch {
            // Streaming Fallback: concatenate raw TS one segment at a time inside autoreleasepool so download is never wasted
            let tsName = StoragePaths.sanitizedFilename("\(baseStem).ts", fallback: "video.ts")
            let outputTSURL = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).ts")
            try? FileManager.default.removeItem(at: outputMP4URL)
            try? FileManager.default.removeItem(at: outputTSURL)
            FileManager.default.createFile(atPath: outputTSURL.path, contents: nil)
            let writer = try FileHandle(forWritingTo: outputTSURL)
            for segURL in segmentURLs {
                if isCancelled {
                    try? writer.close()
                    throw HLSError.cancelled
                }
                autoreleasepool {
                    if let d = try? Data(contentsOf: segURL, options: .mappedIfSafe) {
                        try? writer.write(contentsOf: d)
                    }
                }
            }
            try writer.close()
            shouldCleanupWorkDir = true
            try? FileManager.default.removeItem(at: workDir)
            let finalSize = ((try? FileManager.default.attributesOfItem(atPath: outputTSURL.path)[.size] as? NSNumber)?.int64Value) ?? downloadedBytes
            return (outputTSURL, tsName, finalSize)
        }
    }

    // MARK: - Playlist Resolution & Parsing

    private func makeRequest(url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        if let referrerURL, !referrerURL.isEmpty {
            req.setValue(referrerURL, forHTTPHeaderField: "Referer")
        }
        if let cookieHeader, !cookieHeader.isEmpty {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        return req
    }

    private func fetchData(url: URL) async throws -> Data {
        var attempt = 0
        while true {
            if isCancelled { throw HLSError.cancelled }
            do {
                let (data, response) = try await session.data(for: makeRequest(url: url))
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw BoostError.badHTTPStatus(http.statusCode)
                }
                return data
            } catch {
                if isCancelled { throw HLSError.cancelled }
                attempt += 1
                if attempt >= 4 { throw error }
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 800_000_000)
            }
        }
    }

    private func resolveMediaPlaylist(from url: URL) async throws -> (URL, String) {
        let data = try await fetchData(url: url)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            throw HLSError.emptyPlaylist
        }

        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var bestBandwidth = -1
        var bestVariantURL: URL?

        for (i, line) in lines.enumerated() {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                let bw = Self.extractIntAttribute("BANDWIDTH", from: line) ?? 0
                if i + 1 < lines.count {
                    let nextLine = lines[i + 1]
                    if !nextLine.isEmpty && !nextLine.hasPrefix("#"),
                       let variantURL = URL(string: nextLine, relativeTo: url)?.absoluteURL {
                        if bw >= bestBandwidth {
                            bestBandwidth = bw
                            bestVariantURL = variantURL
                        }
                    }
                }
            }
        }

        if let bestVariantURL {
            let mediaData = try await fetchData(url: bestVariantURL)
            let mediaText = String(data: mediaData, encoding: .utf8) ?? String(data: mediaData, encoding: .ascii) ?? ""
            return (bestVariantURL, mediaText)
        }
        return (url, text)
    }

    private func parseMediaPlaylist(text: String, baseURL: URL) -> (initMapURL: URL?, segments: [HLSSegment]) {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var initMapURL: URL?
        var currentKeyURL: URL?
        var currentIV: Data?
        var currentDuration: Double = 0
        var segments: [HLSSegment] = []

        for line in lines {
            if line.isEmpty { continue }
            if line.hasPrefix("#EXT-X-MAP:") {
                if let uri = Self.extractQuotedAttribute("URI", from: line),
                   let resolved = URL(string: uri, relativeTo: baseURL)?.absoluteURL {
                    initMapURL = resolved
                }
            } else if line.hasPrefix("#EXT-X-KEY:") {
                if line.contains("METHOD=NONE") {
                    currentKeyURL = nil
                    currentIV = nil
                } else if line.contains("METHOD=AES-128"),
                          let uri = Self.extractQuotedAttribute("URI", from: line),
                          let resolved = URL(string: uri, relativeTo: baseURL)?.absoluteURL {
                    currentKeyURL = resolved
                    if let ivHex = Self.extractRawAttribute("IV", from: line) {
                        currentIV = Self.hexToData(ivHex)
                    } else {
                        currentIV = nil
                    }
                }
            } else if line.hasPrefix("#EXTINF:") {
                let val = line.dropFirst("#EXTINF:".count).split(separator: ",").first ?? ""
                currentDuration = Double(val) ?? 0
            } else if !line.hasPrefix("#") {
                if let segURL = URL(string: line, relativeTo: baseURL)?.absoluteURL {
                    segments.append(HLSSegment(
                        index: segments.count,
                        url: segURL,
                        duration: currentDuration,
                        keyURI: currentKeyURL,
                        ivData: currentIV
                    ))
                }
            }
        }
        return (initMapURL, segments)
    }

    private static func extractIntAttribute(_ key: String, from line: String) -> Int? {
        guard let raw = extractRawAttribute(key, from: line) else { return nil }
        return Int(raw)
    }

    private static func extractQuotedAttribute(_ key: String, from line: String) -> String? {
        let pattern = "\(key)=\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }

    private static func extractRawAttribute(_ key: String, from line: String) -> String? {
        let pattern = "\(key)=([^,\\s]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    private static func hexToData(_ hex: String) -> Data? {
        var clean = hex.lowercased()
        if clean.hasPrefix("0x") { clean = String(clean.dropFirst(2)) }
        guard clean.count == 32 else { return nil }
        var out = Data(capacity: 16)
        var idx = clean.startIndex
        for _ in 0..<16 {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            out.append(byte)
            idx = next
        }
        return out
    }

    private static func defaultIV(sequence: Int) -> Data {
        var bigEndian = UInt64(sequence).bigEndian
        var data = Data(count: 8)
        data.append(Data(bytes: &bigEndian, count: 8))
        return data
    }

    private static func decryptAES128CBC(data: Data, key: Data, iv: Data) -> Data? {
        var outLength: size_t = 0
        var outData = Data(count: data.count + kCCBlockSizeAES128)
        let outCount = outData.count
        let status = outData.withUnsafeMutableBytes { outBytes in
            data.withUnsafeBytes { inBytes in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress, kCCKeySizeAES128,
                            ivBytes.baseAddress,
                            inBytes.baseAddress, data.count,
                            outBytes.baseAddress, outCount,
                            &outLength
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        outData.count = outLength
        return outData
    }

    private func exportFMP4Passthrough(source: URL, destination: URL) async -> Bool {
        let asset = AVURLAsset(url: source)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            return false
        }
        exporter.outputURL = destination
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = false
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            exporter.exportAsynchronously {
                cont.resume()
            }
        }
        return exporter.status == .completed
    }
}

// MARK: - Streaming Low-Memory Swift MPEG-TS -> MP4 Remuxer (H.264 / HEVC + AAC)

private enum MPEGTSRemuxer {
    static func remuxSegmentsToMP4(
        segmentURLs: [URL],
        outputMP4URL: URL,
        isCancelled: @escaping @Sendable () async -> Bool,
        onConversionProgress: @escaping @Sendable (Double) async -> Void
    ) async throws {
        // Pass 1: Scan only the first few segments inside autoreleasepool to discover PAT/PMT, SPS/PPS/VPS & AAC config
        let headerParser = TSParser(headersOnly: true)
        for segURL in segmentURLs.prefix(6) {
            if await isCancelled() { throw HLSError.cancelled }
            try autoreleasepool {
                let data = try Data(contentsOf: segURL, options: .mappedIfSafe)
                headerParser.feed(data)
            }
            if headerParser.spsData != nil && headerParser.ppsData != nil && (headerParser.audioPID == nil || headerParser.foundAACConfig) {
                break
            }
        }
        headerParser.flush()

        let vFmt = headerParser.buildVideoFormatDescription()
        let aFmt = headerParser.buildAudioFormatDescription()
        guard vFmt != nil || aFmt != nil else {
            throw HLSError.conversionFailed("No H.264/HEVC video or AAC audio tracks found")
        }

        try? FileManager.default.removeItem(at: outputMP4URL)
        let writer = try AVAssetWriter(outputURL: outputMP4URL, fileType: .mp4)
        // False avoids re-copying the entire movie into memory/temp for fast-start moov move at finishWriting
        writer.shouldOptimizeForNetworkUse = false

        var videoInput: AVAssetWriterInput?
        if let vFmt {
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: vFmt)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                videoInput = input
            }
        }

        var audioInput: AVAssetWriterInput?
        if let aFmt {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: aFmt)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard videoInput != nil || audioInput != nil else {
            throw HLSError.conversionFailed("Could not configure MP4 tracks")
        }

        guard writer.startWriting() else {
            throw HLSError.conversionFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        // Pass 2: Stream one TS segment at a time inside autoreleasepool (interleaved video + audio -> ~8 MB peak RAM)
        let streamParser = TSParser(headersOnly: false)
        streamParser.pmtPID = headerParser.pmtPID
        streamParser.videoPID = headerParser.videoPID
        streamParser.videoStreamType = headerParser.videoStreamType
        streamParser.audioPID = headerParser.audioPID
        streamParser.spsData = headerParser.spsData
        streamParser.ppsData = headerParser.ppsData
        streamParser.vpsData = headerParser.vpsData
        streamParser.aacSampleRate = headerParser.aacSampleRate
        streamParser.aacChannels = headerParser.aacChannels

        var startOrigin: Int64?
        var lastVideoDTS: Int64 = -1
        var lastAudioPTS: Int64 = -1
        var didAppendAnySample = false

        let totalCount = segmentURLs.count
        for (segIndex, segURL) in segmentURLs.enumerated() {
            if await isCancelled() {
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputMP4URL)
                throw HLSError.cancelled
            }

            try autoreleasepool {
                let data = try Data(contentsOf: segURL, options: .mappedIfSafe)
                streamParser.feed(data)
                if segIndex == totalCount - 1 {
                    streamParser.flush()
                }

                if startOrigin == nil {
                    let firstV = streamParser.videoSamples.first?.dts ?? Int64.max
                    let firstA = streamParser.audioSamples.first?.pts ?? Int64.max
                    let minTS = min(firstV, firstA)
                    if minTS != Int64.max {
                        startOrigin = minTS
                    }
                }
                let origin = startOrigin ?? 0
                let sampleRate = max(8000, streamParser.aacSampleRate)
                let audioDur = CMTime(value: 1024, timescale: CMTimeScale(sampleRate))
                let videoDur = CMTime(value: 3000, timescale: 90_000)

                var vIdx = 0
                var aIdx = 0
                let vCount = streamParser.videoSamples.count
                let aCount = streamParser.audioSamples.count

                while vIdx < vCount || aIdx < aCount {
                    if writer.status == .failed {
                        throw HLSError.conversionFailed(writer.error?.localizedDescription ?? "Writer failed")
                    }

                    let takeVideo: Bool = {
                        if vIdx < vCount && aIdx < aCount {
                            return streamParser.videoSamples[vIdx].dts <= streamParser.audioSamples[aIdx].pts
                        }
                        return vIdx < vCount
                    }()

                    if takeVideo {
                        let sample = streamParser.videoSamples[vIdx]
                        vIdx += 1
                        guard let vIn = videoInput, let vFmt else { continue }
                        while !vIn.isReadyForMoreMediaData && writer.status == .writing {
                            Thread.sleep(forTimeInterval: 0.002)
                        }
                        guard writer.status == .writing else { continue }

                        var relDTS = max(0, sample.dts - origin)
                        if relDTS <= lastVideoDTS { relDTS = lastVideoDTS + 1 }
                        let relPTS = max(relDTS, sample.pts - origin)
                        lastVideoDTS = relDTS

                        let pts = CMTime(value: relPTS, timescale: 90_000)
                        let dts = CMTime(value: relDTS, timescale: 90_000)
                        if let sbuf = makeSampleBuffer(data: sample.avccData, format: vFmt, pts: pts, dts: dts, duration: videoDur, isSync: sample.isKeyframe) {
                            vIn.append(sbuf)
                            didAppendAnySample = true
                        }
                    } else {
                        let sample = streamParser.audioSamples[aIdx]
                        aIdx += 1
                        guard let aIn = audioInput, let aFmt else { continue }
                        while !aIn.isReadyForMoreMediaData && writer.status == .writing {
                            Thread.sleep(forTimeInterval: 0.002)
                        }
                        guard writer.status == .writing else { continue }

                        var relPTS = max(0, sample.pts - origin)
                        if relPTS <= lastAudioPTS { relPTS = lastAudioPTS + 1 }
                        lastAudioPTS = relPTS

                        let pts = CMTime(value: relPTS, timescale: 90_000)
                        if let sbuf = makeSampleBuffer(data: sample.payload, format: aFmt, pts: pts, dts: pts, duration: audioDur, isSync: true) {
                            aIn.append(sbuf)
                            didAppendAnySample = true
                        }
                    }
                }

                // Release all samples of this segment immediately before reading the next segment
                streamParser.videoSamples.removeAll(keepingCapacity: false)
                streamParser.audioSamples.removeAll(keepingCapacity: false)
            }

            if segIndex % 3 == 0 || segIndex == totalCount - 1 {
                await onConversionProgress(Double(segIndex + 1) / Double(max(1, totalCount)))
            }
        }

        guard didAppendAnySample else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputMP4URL)
            throw HLSError.conversionFailed("No decodable samples written")
        }

        videoInput?.markAsFinished()
        audioInput?.markAsFinished()

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                cont.resume()
            }
        }

        if writer.status != .completed {
            try? FileManager.default.removeItem(at: outputMP4URL)
            throw HLSError.conversionFailed(writer.error?.localizedDescription ?? "finishWriting failed")
        }
    }

    private static func makeSampleBuffer(
        data: Data,
        format: CMFormatDescription,
        pts: CMTime,
        dts: CMTime,
        duration: CMTime,
        isSync: Bool
    ) -> CMSampleBuffer? {
        guard !data.isEmpty else { return nil }
        var blockBuffer: CMBlockBuffer?
        let status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: data.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: data.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == kCMBlockBufferNoErr, let block = blockBuffer else { return nil }

        let copyStatus = data.withUnsafeBytes { ptr in
            CMBlockBufferReplaceDataBytes(with: ptr.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }

        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: pts, decodeTimeStamp: dts)
        var size = data.count
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &size,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let sb = sampleBuffer else { return nil }

        if !isSync, let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sb
    }

    private struct VideoSample {
        let avccData: Data
        let pts: Int64
        let dts: Int64
        let isKeyframe: Bool
    }

    private struct AudioSample {
        let payload: Data
        let pts: Int64
    }

    private final class TSParser {
        let headersOnly: Bool
        private var remainder = Data()
        var pmtPID: UInt16?
        var videoPID: UInt16?
        var videoStreamType: UInt8 = 0
        var audioPID: UInt16?

        private var videoPESBuffer = Data()
        private var audioPESBuffer = Data()

        var spsData: Data?
        var ppsData: Data?
        var vpsData: Data?
        var aacSampleRate: Int = 44100
        var aacChannels: Int = 2
        var foundAACConfig = false

        var videoSamples: [VideoSample] = []
        var audioSamples: [AudioSample] = []

        init(headersOnly: Bool = false) {
            self.headersOnly = headersOnly
        }

        func feed(_ chunk: Data) {
            var buf = remainder
            buf.append(chunk)
            var offset = 0
            let count = buf.count
            while offset + 188 <= count {
                if buf[offset] != 0x47 {
                    offset += 1
                    continue
                }
                parsePacket(buf, at: offset)
                offset += 188
            }
            remainder = offset < count ? buf.subdata(in: offset..<count) : Data()
        }

        func flush() {
            if !videoPESBuffer.isEmpty { processVideoPES(videoPESBuffer); videoPESBuffer.removeAll() }
            if !audioPESBuffer.isEmpty { processAudioPES(audioPESBuffer); audioPESBuffer.removeAll() }
        }

        private func parsePacket(_ pkt: Data, at base: Int) {
            guard base + 188 <= pkt.count else { return }
            let pusi = (pkt[base + 1] & 0x40) != 0
            let pid = (UInt16(pkt[base + 1] & 0x1F) << 8) | UInt16(pkt[base + 2])
            let afc = (pkt[base + 3] >> 4) & 0x03
            var payloadStart = 4
            if afc == 2 { return }
            if afc == 3 {
                let adaptLen = Int(pkt[base + 4])
                payloadStart = 5 + adaptLen
            }
            guard payloadStart >= 4 && payloadStart < 188 else { return }
            let payload = pkt.subdata(in: (base + payloadStart)..<(base + 188))

            if pid == 0x0000 {
                parsePAT(payload, pusi: pusi)
            } else if pid == pmtPID {
                parsePMT(payload, pusi: pusi)
            } else if pid == videoPID {
                if pusi && !videoPESBuffer.isEmpty {
                    processVideoPES(videoPESBuffer)
                    videoPESBuffer.removeAll(keepingCapacity: true)
                }
                if videoPESBuffer.count < 4_194_304 {
                    videoPESBuffer.append(payload)
                }
            } else if pid == audioPID {
                if pusi && !audioPESBuffer.isEmpty {
                    processAudioPES(audioPESBuffer)
                    audioPESBuffer.removeAll(keepingCapacity: true)
                }
                if audioPESBuffer.count < 1_048_576 {
                    audioPESBuffer.append(payload)
                }
            }
        }

        private func parsePAT(_ payload: Data, pusi: Bool) {
            guard !payload.isEmpty else { return }
            var idx = pusi ? (1 + Int(payload[0])) : 0
            guard idx >= 0, idx + 8 < payload.count else { return }
            let sectionLen = (Int(payload[idx + 1] & 0x0F) << 8) | Int(payload[idx + 2])
            guard sectionLen >= 9 else { return }
            idx += 8
            let end = min(payload.count, idx + sectionLen - 9)
            while idx + 4 <= end {
                let progNum = (UInt16(payload[idx]) << 8) | UInt16(payload[idx + 1])
                let pid = (UInt16(payload[idx + 2] & 0x1F) << 8) | UInt16(payload[idx + 3])
                if progNum != 0 {
                    pmtPID = pid
                    return
                }
                idx += 4
            }
        }

        private func parsePMT(_ payload: Data, pusi: Bool) {
            guard !payload.isEmpty else { return }
            var idx = pusi ? (1 + Int(payload[0])) : 0
            guard idx >= 0, idx + 12 <= payload.count else { return }
            let sectionLen = (Int(payload[idx + 1] & 0x0F) << 8) | Int(payload[idx + 2])
            let progInfoLen = (Int(payload[idx + 10] & 0x0F) << 8) | Int(payload[idx + 11])
            guard sectionLen >= 13 else { return }
            let sectionEnd = min(payload.count, idx + 3 + sectionLen - 4)
            idx += 12 + progInfoLen
            guard idx <= sectionEnd else { return }
            while idx + 5 <= sectionEnd {
                let streamType = payload[idx]
                let elemPID = (UInt16(payload[idx + 1] & 0x1F) << 8) | UInt16(payload[idx + 2])
                let esInfoLen = (Int(payload[idx + 3] & 0x0F) << 8) | Int(payload[idx + 4])
                if streamType == 0x1B || streamType == 0x24 {
                    videoPID = elemPID
                    videoStreamType = streamType
                } else if streamType == 0x0F {
                    audioPID = elemPID
                }
                idx += 5 + esInfoLen
            }
        }

        private func parsePESHeader(_ pes: Data) -> (pts: Int64, dts: Int64, bodyOffset: Int)? {
            guard pes.count >= 9, pes[0] == 0x00, pes[1] == 0x00, pes[2] == 0x01 else { return nil }
            let flags = pes[7]
            let hdrLen = Int(pes[8])
            let bodyOffset = 9 + hdrLen
            guard bodyOffset <= pes.count else { return nil }
            var pts: Int64 = 0
            var dts: Int64 = 0
            if (flags & 0x80) != 0 && pes.count >= 14 {
                pts = readTimestamp(pes, at: 9)
                dts = pts
            }
            if (flags & 0x40) != 0 && pes.count >= 19 {
                dts = readTimestamp(pes, at: 14)
            }
            return (pts, dts, bodyOffset)
        }

        private func readTimestamp(_ d: Data, at off: Int) -> Int64 {
            let b0 = Int64(d[off] & 0x0E) << 29
            let b1 = Int64(d[off + 1]) << 22
            let b2 = Int64(d[off + 2] & 0xFE) << 14
            let b3 = Int64(d[off + 3]) << 7
            let b4 = Int64(d[off + 4] >> 1)
            return b0 | b1 | b2 | b3 | b4
        }

        private func processVideoPES(_ pes: Data) {
            guard let hdr = parsePESHeader(pes) else { return }
            let es = pes.subdata(in: hdr.bodyOffset..<pes.count)
            let nalus = splitAnnexBNALUs(es)
            var avcc = Data()
            var isKey = false

            for nalu in nalus {
                guard let firstByte = nalu.first else { continue }
                if videoStreamType == 0x24 {
                    // HEVC
                    let naluType = (firstByte >> 1) & 0x3F
                    if naluType == 32 { vpsData = nalu; continue }
                    if naluType == 33 { spsData = nalu; continue }
                    if naluType == 34 { ppsData = nalu; continue }
                    if naluType == 35 { continue } // AUD
                    if naluType == 19 || naluType == 20 { isKey = true }
                } else {
                    // H.264
                    let naluType = firstByte & 0x1F
                    if naluType == 7 { spsData = nalu; continue }
                    if naluType == 8 { ppsData = nalu; continue }
                    if naluType == 9 { continue } // AUD
                    if naluType == 5 { isKey = true }
                }
                var lenBE = UInt32(nalu.count).bigEndian
                avcc.append(Data(bytes: &lenBE, count: 4))
                avcc.append(nalu)
            }
            if !headersOnly && !avcc.isEmpty {
                videoSamples.append(VideoSample(avccData: avcc, pts: hdr.pts, dts: hdr.dts, isKeyframe: isKey))
            }
        }

        private func processAudioPES(_ pes: Data) {
            guard let hdr = parsePESHeader(pes) else { return }
            let es = pes.subdata(in: hdr.bodyOffset..<pes.count)
            var offset = 0
            var frameIndex = 0
            let srTable = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

            while offset + 7 <= es.count {
                guard es[offset] == 0xFF && (es[offset + 1] & 0xF0) == 0xF0 else {
                    offset += 1
                    continue
                }
                let protectionAbsent = (es[offset + 1] & 0x01) != 0
                let srIdx = Int((es[offset + 2] >> 2) & 0x0F)
                let chanCfg = Int(((es[offset + 2] & 0x01) << 2) | ((es[offset + 3] >> 6) & 0x03))
                let frameLen = (Int(es[offset + 3] & 0x03) << 11) | (Int(es[offset + 4]) << 3) | Int((es[offset + 5] >> 5) & 0x07)
                let adtsHdrLen = protectionAbsent ? 7 : 9

                guard frameLen > adtsHdrLen, offset + frameLen <= es.count else { break }
                if srIdx < srTable.count { aacSampleRate = srTable[srIdx] }
                if chanCfg > 0 { aacChannels = chanCfg }
                foundAACConfig = true

                if !headersOnly {
                    let rawAAC = es.subdata(in: (offset + adtsHdrLen)..<(offset + frameLen))
                    let framePTS = hdr.pts + Int64(Double(frameIndex) * (1024.0 * 90_000.0 / Double(max(8000, aacSampleRate))))
                    audioSamples.append(AudioSample(payload: rawAAC, pts: framePTS))
                }
                offset += frameLen
                frameIndex += 1
            }
        }

        private func splitAnnexBNALUs(_ data: Data) -> [Data] {
            var nalus: [Data] = []
            var i = 0
            var naluStart: Int?
            while i + 2 < data.count {
                let is3Byte = (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1)
                let is4Byte = (i + 3 < data.count && data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 0 && data[i + 3] == 1)
                if is3Byte || is4Byte {
                    if let start = naluStart, i > start {
                        nalus.append(data.subdata(in: start..<i))
                    }
                    i += is4Byte ? 4 : 3
                    naluStart = i
                    continue
                }
                i += 1
            }
            if let start = naluStart, start < data.count {
                nalus.append(data.subdata(in: start..<data.count))
            }
            return nalus
        }

        func buildVideoFormatDescription() -> CMVideoFormatDescription? {
            guard let sps = spsData, let pps = ppsData else { return nil }
            var desc: CMVideoFormatDescription?
            if videoStreamType == 0x24, let vps = vpsData {
                let status = vps.withUnsafeBytes { vp in
                    sps.withUnsafeBytes { sp in
                        pps.withUnsafeBytes { pp in
                            let ptrs = [vp.bindMemory(to: UInt8.self).baseAddress!,
                                        sp.bindMemory(to: UInt8.self).baseAddress!,
                                        pp.bindMemory(to: UInt8.self).baseAddress!]
                            let sizes = [vps.count, sps.count, pps.count]
                            return ptrs.withUnsafeBufferPointer { ptrBuf in
                                sizes.withUnsafeBufferPointer { sizeBuf in
                                    CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                                        allocator: kCFAllocatorDefault,
                                        parameterSetCount: 3,
                                        parameterSetPointers: ptrBuf.baseAddress!,
                                        parameterSetSizes: sizeBuf.baseAddress!,
                                        nalUnitHeaderLength: 4,
                                        extensions: nil,
                                        formatDescriptionOut: &desc
                                    )
                                }
                            }
                        }
                    }
                }
                return status == noErr ? desc : nil
            } else {
                let status = sps.withUnsafeBytes { sp in
                    pps.withUnsafeBytes { pp in
                        let ptrs = [sp.bindMemory(to: UInt8.self).baseAddress!,
                                    pp.bindMemory(to: UInt8.self).baseAddress!]
                        let sizes = [sps.count, pps.count]
                        return ptrs.withUnsafeBufferPointer { ptrBuf in
                            sizes.withUnsafeBufferPointer { sizeBuf in
                                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                                    allocator: kCFAllocatorDefault,
                                    parameterSetCount: 2,
                                    parameterSetPointers: ptrBuf.baseAddress!,
                                    parameterSetSizes: sizeBuf.baseAddress!,
                                    nalUnitHeaderLength: 4,
                                    formatDescriptionOut: &desc
                                )
                            }
                        }
                    }
                }
                return status == noErr ? desc : nil
            }
        }

        func buildAudioFormatDescription() -> CMAudioFormatDescription? {
            guard foundAACConfig || !audioSamples.isEmpty else { return nil }
            var asbd = AudioStreamBasicDescription(
                mSampleRate: Float64(aacSampleRate),
                mFormatID: kAudioFormatMPEG4AAC,
                mFormatFlags: 0,
                mBytesPerPacket: 0,
                mFramesPerPacket: 1024,
                mBytesPerFrame: 0,
                mChannelsPerFrame: UInt32(max(1, aacChannels)),
                mBitsPerChannel: 0,
                mReserved: 0
            )
            var desc: CMAudioFormatDescription?
            let status = CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &asbd,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: 0,
                magicCookie: nil,
                extensions: nil,
                formatDescriptionOut: &desc
            )
            return status == noErr ? desc : nil
        }
    }
}
