import Foundation
import Network
import Security

public final class InterfaceAvailabilityMonitor: ObservableObject {
    public static let shared = InterfaceAvailabilityMonitor()

    @Published public private(set) var wifiAvailable: Bool = false
    @Published public private(set) var cellularAvailable: Bool = false
    @Published public private(set) var anyNetworkAvailable: Bool = false

    private let generalMonitor = NWPathMonitor()
    private let wifiMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private let cellularMonitor = NWPathMonitor(requiredInterfaceType: .cellular)
    private let queue = DispatchQueue(label: "com.vntm.bolt.pathmonitor")

    private init() {
        generalMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                self?.anyNetworkAvailable = satisfied
            }
        }
        wifiMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                self?.wifiAvailable = satisfied
            }
        }
        cellularMonitor.pathUpdateHandler = { [weak self] path in
            // On iOS when Wi-Fi is primary, Cellular often reports `.requiresConnection` (dormant but ready on demand)
            let satisfied = (path.status == .satisfied || path.status == .requiresConnection)
                && path.unsatisfiedReason != .cellularDenied
            Task { @MainActor [weak self] in
                self?.cellularAvailable = satisfied
            }
        }
        generalMonitor.start(queue: queue)
        wifiMonitor.start(queue: queue)
        cellularMonitor.start(queue: queue)

        // Seed initial state synchronously from currentPath
        let initAny = (generalMonitor.currentPath.status == .satisfied)
        let initWifi = (wifiMonitor.currentPath.status == .satisfied)
        let initCellPath = cellularMonitor.currentPath
        let initCell = (initCellPath.status == .satisfied || initCellPath.status == .requiresConnection)
            && initCellPath.unsatisfiedReason != .cellularDenied
        self.anyNetworkAvailable = initAny
        self.wifiAvailable = initWifi
        self.cellularAvailable = initCell
    }
}

public struct RemoteFileProbeResult: Sendable {
    public let resolvedURL: URL
    public let filename: String
    public let totalBytes: Int64
    public let supportsByteRanges: Bool
    public let mimeType: String?
    public let eTag: String?
    public let lastModified: String?

    /// Header-only URLSession delegate that cancels immediately once response headers arrive,
    /// guaranteeing 0 body bytes are downloaded even if a server ignores `Range` and returns 200 OK.
    private final class HeaderOnlyProbeDelegate: NSObject, URLSessionDataDelegate {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<HTTPURLResponse, Error>?
        private var didFinish = false

        func probe(request: URLRequest) async throws -> HTTPURLResponse {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 15
            let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
            defer { session.invalidateAndCancel() }

            return try await withCheckedThrowingContinuation { cont in
                lock.lock()
                self.continuation = cont
                lock.unlock()
                let task = session.dataTask(with: request)
                task.resume()
            }
        }

        private func finish(_ result: Result<HTTPURLResponse, Error>) {
            lock.lock()
            guard !didFinish, let cont = continuation else {
                lock.unlock()
                return
            }
            didFinish = true
            continuation = nil
            lock.unlock()
            cont.resume(with: result)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler(.cancel)
            if let http = response as? HTTPURLResponse {
                finish(.success(http))
            } else {
                finish(.failure(BoostError.badHTTPStatus(-1)))
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error {
                let ns = error as NSError
                if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                    return
                }
                finish(.failure(error))
            } else {
                finish(.failure(BoostError.badHTTPStatus(-1)))
            }
        }
    }

    public static func inspect(
        url: URL,
        userAgent: String? = nil,
        referrerURL: String? = nil,
        cookieHeader: String? = nil
    ) async throws -> RemoteFileProbeResult {
        let effectiveUA = userAgent ?? BrowserUserAgentPreset.chromeIOS.userAgentString
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 15
        req.setValue(effectiveUA, forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        if let referrerURL, !referrerURL.isEmpty {
            req.setValue(referrerURL, forHTTPHeaderField: "Referer")
        }
        if let cookieHeader, !cookieHeader.isEmpty {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        if let (_, response) = try? await URLSession.shared.data(for: req),
           let http = response as? HTTPURLResponse,
           (200..<400).contains(http.statusCode) {
            let resolved = http.url ?? url
            let len = http.expectedContentLength > 0 ? http.expectedContentLength : 0
            let acceptRanges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
            let name = extractFilename(from: http, fallbackURL: resolved)
            if len > 0 && acceptRanges {
                return RemoteFileProbeResult(
                    resolvedURL: resolved,
                    filename: name,
                    totalBytes: len,
                    supportsByteRanges: true,
                    mimeType: http.mimeType,
                    eTag: http.value(forHTTPHeaderField: "ETag"),
                    lastModified: http.value(forHTTPHeaderField: "Last-Modified")
                )
            }
        }

        // Header-only byte-range 0-0 GET probe (cancels immediately on headers; never downloads body!)
        var rangeReq = URLRequest(url: url)
        rangeReq.httpMethod = "GET"
        rangeReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        rangeReq.setValue(effectiveUA, forHTTPHeaderField: "User-Agent")
        rangeReq.setValue("*/*", forHTTPHeaderField: "Accept")
        if let referrerURL, !referrerURL.isEmpty {
            rangeReq.setValue(referrerURL, forHTTPHeaderField: "Referer")
        }
        if let cookieHeader, !cookieHeader.isEmpty {
            rangeReq.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        rangeReq.timeoutInterval = 15

        let rHttp = try await HeaderOnlyProbeDelegate().probe(request: rangeReq)
        guard (200..<300).contains(rHttp.statusCode) else {
            throw BoostError.badHTTPStatus(rHttp.statusCode)
        }
        let resolved = rHttp.url ?? url
        let name = extractFilename(from: rHttp, fallbackURL: resolved)
        let eTag = rHttp.value(forHTTPHeaderField: "ETag")
        let lastMod = rHttp.value(forHTTPHeaderField: "Last-Modified")

        if rHttp.statusCode == 206,
           let contentRange = rHttp.value(forHTTPHeaderField: "Content-Range"),
           let totalStr = contentRange.split(separator: "/").last,
           let total = Int64(totalStr) {
            return RemoteFileProbeResult(
                resolvedURL: resolved,
                filename: name,
                totalBytes: total,
                supportsByteRanges: true,
                mimeType: rHttp.mimeType,
                eTag: eTag,
                lastModified: lastMod
            )
        }

        let acceptRanges = (rHttp.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
        let len = rHttp.expectedContentLength > 0 ? rHttp.expectedContentLength : 0
        return RemoteFileProbeResult(
            resolvedURL: resolved,
            filename: name,
            totalBytes: len,
            supportsByteRanges: acceptRanges,
            mimeType: rHttp.mimeType,
            eTag: eTag,
            lastModified: lastMod
        )
    }

    public static func extractFilename(from http: HTTPURLResponse, fallbackURL: URL) -> String {
        if let disp = http.value(forHTTPHeaderField: "Content-Disposition") {
            let patterns = [#"filename\*=UTF-8''([^;\r\n]+)"#, #"filename="([^"]+)""#, #"filename=([^;\r\n]+)"#]
            for pattern in patterns {
                if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                   let m = regex.firstMatch(in: disp, range: NSRange(disp.startIndex..., in: disp)),
                   let r = Range(m.range(at: 1), in: disp) {
                    let raw = String(disp[r]).removingPercentEncoding ?? String(disp[r])
                    if !raw.isEmpty { return StoragePaths.sanitizedFilename(raw) }
                }
            }
        }
        if let suggested = http.suggestedFilename, !suggested.isEmpty, suggested != "Unknown" {
            return StoragePaths.sanitizedFilename(suggested)
        }
        let last = fallbackURL.lastPathComponent
        return last.isEmpty ? "download.bin" : StoragePaths.sanitizedFilename(last)
    }
}

private struct BoostCheckpoint: Codable {
    let url: String
    let totalBytes: Int64
    let eTag: String?
    let lastModified: String?
    let boundarySignature: String?
    let chunks: [ChunkProgressRecord]
}

private final class RandomAccessStagingFile {
    private let lock = NSLock()
    private let handle: FileHandle

    init(url: URL, preallocateBytes: Int64) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        self.handle = try FileHandle(forWritingTo: url)
        if preallocateBytes > 0 {
            let currentSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            if currentSize < preallocateBytes {
                try handle.truncate(atOffset: UInt64(preallocateBytes))
            }
        }
    }

    func write(_ data: Data, at offset: Int64) throws {
        lock.lock()
        defer { lock.unlock() }
        try handle.seek(toOffset: UInt64(offset))
        try handle.write(contentsOf: data)
    }

    func synchronize() {
        lock.lock()
        defer { lock.unlock() }
        try? handle.synchronize()
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        try? handle.synchronize()
        try? handle.close()
    }
}

public struct BoostProgressSnapshot: Sendable {
    public let totalBytes: Int64
    public let receivedBytes: Int64
    public let wifiBytesPerSec: Double
    public let cellularBytesPerSec: Double
    public let activeWifiConnections: Int
    public let activeCellularConnections: Int
    public let supportsByteRanges: Bool
    public let eTag: String?
    public let lastModified: String?
    public let chunks: [ChunkProgressRecord]
    public let suggestedTitle: String
}

public enum BoostError: LocalizedError {
    case invalidURL
    case badHTTPStatus(Int)
    case cancelled
    case cellularRedirectOrUnsupported

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "The download URL is invalid."
        case .badHTTPStatus(let code): return "Server returned HTTP \(code)."
        case .cancelled: return "Download paused."
        case .cellularRedirectOrUnsupported: return "Cellular lane fallback."
        }
    }
}

public actor DualBoostJob {
    public let id: UUID
    private var currentURL: URL
    private let stagingFileURL: URL
    private let checkpointURL: URL
    private let boostEnabled: Bool
    private let partsTargetCount: Int
    private let wifiMaxStreams: Int
    private let cellularMaxStreams: Int
    private let userAgent: String
    private let referrerURL: String?
    private let cookieHeader: String?

    private var chunks: [ChunkProgressRecord] = []
    private var totalBytes: Int64 = 0
    private var supportsRanges: Bool = false
    private var eTag: String?
    private var lastModified: String?
    private var suggestedTitle: String
    private var isCancelled = false

    private var wifiWindowBytes: Int64 = 0
    private var cellWindowBytes: Int64 = 0
    private var lastSampleTime = Date()
    private var lastCheckpointSaveTime = Date.distantPast
    private var wifiSpeed: Double = 0
    private var cellSpeed: Double = 0
    private var activeWifiCount = 0
    private var activeCellCount = 0
    private var consecutiveTransientErrors = 0

    private lazy var wifiSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.allowsCellularAccess = false
        cfg.allowsExpensiveNetworkAccess = false
        cfg.allowsConstrainedNetworkAccess = true
        cfg.waitsForConnectivity = true
        cfg.httpMaximumConnectionsPerHost = 10
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 7200
        return URLSession(configuration: cfg)
    }()

    private lazy var resilientSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.allowsCellularAccess = true
        cfg.allowsExpensiveNetworkAccess = true
        cfg.allowsConstrainedNetworkAccess = true
        cfg.waitsForConnectivity = true
        cfg.httpMaximumConnectionsPerHost = 10
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 7200
        return URLSession(configuration: cfg)
    }()

    public init(
        id: UUID,
        url: URL,
        suggestedTitle: String,
        boostEnabled: Bool,
        partsTargetCount: Int,
        wifiMaxStreams: Int,
        cellularMaxStreams: Int,
        priorChunks: [ChunkProgressRecord] = [],
        userAgent: String? = nil,
        referrerURL: String? = nil,
        cookieHeader: String? = nil
    ) {
        self.id = id
        self.currentURL = url
        self.suggestedTitle = suggestedTitle
        self.boostEnabled = boostEnabled
        self.partsTargetCount = max(1, min(32, partsTargetCount))
        self.wifiMaxStreams = wifiMaxStreams
        self.cellularMaxStreams = cellularMaxStreams
        self.chunks = priorChunks
        self.userAgent = userAgent ?? BrowserUserAgentPreset.chromeIOS.userAgentString
        self.referrerURL = referrerURL
        self.cookieHeader = cookieHeader
        self.stagingFileURL = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).boltpart")
        self.checkpointURL = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).boltmeta")
    }

    public func flushCheckpoint() {
        saveCheckpoint(force: true)
    }

    public func cancel() {
        isCancelled = true
        saveCheckpoint(force: true)
        wifiSession.invalidateAndCancel()
        resilientSession.invalidateAndCancel()
    }

    public func run(
        onProgress: @escaping @Sendable (BoostProgressSnapshot) async -> Void
    ) async throws -> (stagedURL: URL, finalFilename: String, totalBytes: Int64) {
        isCancelled = false

        let probe = try await probeWithRetry(url: currentURL)
        self.currentURL = probe.resolvedURL
        self.totalBytes = probe.totalBytes
        self.supportsRanges = probe.supportsByteRanges
        self.eTag = probe.eTag
        self.lastModified = probe.lastModified
        if !probe.filename.isEmpty {
            self.suggestedTitle = probe.filename
        }

        if probe.supportsByteRanges && probe.totalBytes > 65_536 {
            try await runMultiPathRangeDownload(onProgress: onProgress)
        } else {
            try await runSingleStreamDownload(onProgress: onProgress)
        }

        try? FileManager.default.removeItem(at: checkpointURL)
        return (stagingFileURL, suggestedTitle, totalBytes)
    }

    private func probeWithRetry(url: URL) async throws -> RemoteFileProbeResult {
        var attempts = 0
        while true {
            if isCancelled { throw BoostError.cancelled }
            do {
                return try await RemoteFileProbeResult.inspect(
                    url: url,
                    userAgent: userAgent,
                    referrerURL: referrerURL,
                    cookieHeader: cookieHeader
                )
            } catch {
                attempts += 1
                if !Self.isTransientNetworkError(error) || attempts >= 6 {
                    throw error
                }
                await waitForConnectivityOrBackoff(attempt: attempts)
            }
        }
    }

    // MARK: - Multi-Path Dual-Radio Scheduler

    private func runMultiPathRangeDownload(
        onProgress: @escaping @Sendable (BoostProgressSnapshot) async -> Void
    ) async throws {
        restoreOrBuildChunks()
        let writer = try RandomAccessStagingFile(url: stagingFileURL, preallocateBytes: totalBytes)
        defer {
            saveCheckpoint(force: true)
            writer.close()
        }

        await emitProgress(to: onProgress)

        let telemetryTask = Task {
            while !Task.isCancelled && !isCancelled {
                try? await Task.sleep(nanoseconds: 350_000_000)
                await emitProgress(to: onProgress)
                await saveCheckpoint(force: false)
            }
        }
        defer { telemetryTask.cancel() }

        let (wifiAvail, cellAvail) = await MainActor.run {
            (InterfaceAvailabilityMonitor.shared.wifiAvailable, InterfaceAvailabilityMonitor.shared.cellularAvailable)
        }
        let scheme = currentURL.scheme?.lowercased()
        let canUseRawCell = boostEnabled && wifiAvail && cellAvail && (scheme == "https" || scheme == "http")
        let partCap = max(1, chunks.filter { !$0.isComplete }.count)
        let cellWorkers = (canUseRawCell && partCap >= 2) ? min(max(1, partCap / 2), max(1, cellularMaxStreams)) : 0
        let primaryWorkers = min(max(1, partCap - cellWorkers), max(1, wifiMaxStreams))

        try await withThrowingTaskGroup(of: Void.self) { group in
            let maxCount = max(primaryWorkers, cellWorkers)
            for i in 0..<maxCount {
                if i < cellWorkers {
                    group.addTask {
                        try await self.workerLoop(lane: .cellularActive, preferStrictWifi: true, writer: writer)
                    }
                }
                if i < primaryWorkers {
                    group.addTask {
                        try await self.workerLoop(lane: .wifiActive, preferStrictWifi: canUseRawCell, writer: writer)
                    }
                }
            }
            try await group.waitForAll()
        }

        if isCancelled {
            saveCheckpoint(force: true)
            throw BoostError.cancelled
        }

        await emitProgress(to: onProgress)
    }

    private func restoreOrBuildChunks() {
        let fileExists = FileManager.default.fileExists(atPath: stagingFileURL.path)

        // 1. Prefer .boltmeta file on disk
        if fileExists,
           let data = try? Data(contentsOf: checkpointURL),
           let ck = try? JSONDecoder().decode(BoostCheckpoint.self, from: data),
           ck.totalBytes == totalBytes,
           metadataMatches(savedETag: ck.eTag, savedLastMod: ck.lastModified) {
            self.chunks = sanitizeRestoredChunks(ck.chunks)
            if !self.chunks.isEmpty { return }
        }

        // 2. Fallback to chunks persisted in DownloadItem (if .boltmeta wasn't flushed before termination)
        if fileExists && !chunks.isEmpty {
            let sumTotal = chunks.reduce(Int64(0)) { $0 + $1.totalLength }
            if sumTotal == totalBytes {
                self.chunks = sanitizeRestoredChunks(chunks)
                return
            }
        }

        // 3. Build fresh chunks honoring user's Settings -> downloadPartsCount (1...32)
        let desiredParts = Int64(max(1, min(32, partsTargetCount)))
        let rawChunk = max(65_536, (totalBytes + desiredParts - 1) / desiredParts)
        let alignedChunk = desiredParts == 1 ? totalBytes : (((rawChunk + 4095) / 4096) * 4096)

        var built: [ChunkProgressRecord] = []
        var offset: Int64 = 0
        var idx = 0
        while offset < totalBytes {
            let end = (idx == Int(desiredParts) - 1) ? (totalBytes - 1) : min(totalBytes - 1, offset + alignedChunk - 1)
            built.append(ChunkProgressRecord(id: idx, start: offset, end: end))
            offset = end + 1
            idx += 1
        }
        self.chunks = built
        saveCheckpoint(force: true)
    }

    private func metadataMatches(savedETag: String?, savedLastMod: String?) -> Bool {
        if let savedETag, let currentETag = eTag, !savedETag.isEmpty, !currentETag.isEmpty {
            return savedETag == currentETag
        }
        if let savedLastMod, let currentLastMod = lastModified, !savedLastMod.isEmpty, !currentLastMod.isEmpty {
            return savedLastMod == currentLastMod
        }
        return true
    }

    private func sanitizeRestoredChunks(_ source: [ChunkProgressRecord]) -> [ChunkProgressRecord] {
        source.map { rec in
            var copy = rec
            if copy.isComplete {
                copy.downloaded = copy.totalLength
                copy.state = .completed
            } else {
                // Keep exact partial downloaded bytes up to totalLength - 1!
                copy.downloaded = max(0, min(copy.totalLength - 1, copy.downloaded))
                copy.state = .pending
            }
            return copy
        }
    }

    private func nextPendingChunkIndex(for lane: ChunkLaneState) -> Int? {
        if let idx = chunks.firstIndex(where: { $0.state == .pending && !$0.isComplete }) {
            chunks[idx].state = lane
            return idx
        }
        return nil
    }

    private func markChunkProgress(index: Int, deltaBytes: Int64, lane: ChunkLaneState) {
        guard chunks.indices.contains(index) else { return }
        chunks[index].downloaded = min(chunks[index].totalLength, chunks[index].downloaded + deltaBytes)
        if lane == .wifiActive {
            wifiWindowBytes += deltaBytes
        } else {
            cellWindowBytes += deltaBytes
        }
        consecutiveTransientErrors = 0
    }

    private func finishChunk(index: Int) {
        guard chunks.indices.contains(index) else { return }
        chunks[index].downloaded = chunks[index].totalLength
        chunks[index].state = .completed
        saveCheckpoint(force: true)
    }

    private func requeueChunkKeepingProgress(index: Int) {
        guard chunks.indices.contains(index) else { return }
        if chunks[index].isComplete {
            chunks[index].state = .completed
        } else {
            chunks[index].state = .pending
        }
        saveCheckpoint(force: true)
    }

    private func workerLoop(lane: ChunkLaneState, preferStrictWifi: Bool, writer: RandomAccessStagingFile) async throws {
        var cellErrorCount = 0
        while !isCancelled {
            guard let idx = nextPendingChunkIndex(for: lane) else {
                return
            }
            let chunk = chunks[idx]
            let startOffset = chunk.start + chunk.downloaded
            if startOffset > chunk.end {
                finishChunk(index: idx)
                continue
            }

            let (wifiUp, cellUp) = await MainActor.run {
                (InterfaceAvailabilityMonitor.shared.wifiAvailable, InterfaceAvailabilityMonitor.shared.cellularAvailable)
            }
            let useWifiOnlySession = (lane == .wifiActive) && preferStrictWifi && wifiUp && consecutiveTransientErrors == 0
            let effectiveLane: ChunkLaneState = {
                if lane == .cellularActive { return .cellularActive }
                if useWifiOnlySession || wifiUp { return .wifiActive }
                return cellUp ? .cellularActive : .wifiActive
            }()

            if effectiveLane == .wifiActive { activeWifiCount += 1 } else { activeCellCount += 1 }

            do {
                if lane == .wifiActive {
                    let sessionToUse = useWifiOnlySession ? wifiSession : resilientSession

                    try await fetchChunkViaURLSession(
                        session: sessionToUse,
                        rangeStart: startOffset,
                        rangeEnd: chunk.end,
                        writer: writer
                    ) { delta in
                        await self.markChunkProgress(index: idx, deltaBytes: delta, lane: effectiveLane)
                    }
                } else {
                    try await fetchChunkViaCellularNWConnection(
                        chunkID: chunk.id,
                        rangeStart: startOffset,
                        rangeEnd: chunk.end,
                        writer: writer
                    ) { delta in
                        await self.markChunkProgress(index: idx, deltaBytes: delta, lane: .cellularActive)
                    }
                    cellErrorCount = 0
                }

                if effectiveLane == .wifiActive { activeWifiCount = max(0, activeWifiCount - 1) } else { activeCellCount = max(0, activeCellCount - 1) }
                finishChunk(index: idx)
            } catch {
                if effectiveLane == .wifiActive { activeWifiCount = max(0, activeWifiCount - 1) } else { activeCellCount = max(0, activeCellCount - 1) }
                requeueChunkKeepingProgress(index: idx)

                if isCancelled { throw BoostError.cancelled }

                if lane == .cellularActive {
                    cellErrorCount += 1
                    if cellErrorCount < 3 {
                        try? await Task.sleep(nanoseconds: UInt64(cellErrorCount) * 500_000_000)
                        continue
                    }
                    // Yield after retries so Wi-Fi/resilient URLSession finishes the chunk seamlessly
                    return
                }

                if Self.isTransientNetworkError(error) && consecutiveTransientErrors < 10 {
                    consecutiveTransientErrors += 1
                    await waitForConnectivityOrBackoff(attempt: consecutiveTransientErrors)
                    continue
                }

                throw error
            }
        }
    }

    private func applyBrowserHeaders(to req: inout URLRequest) {
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        if let referrerURL, !referrerURL.isEmpty {
            req.setValue(referrerURL, forHTTPHeaderField: "Referer")
        }
        if let cookieHeader, !cookieHeader.isEmpty {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
    }

    private func fetchChunkViaURLSession(
        session: URLSession,
        rangeStart: Int64,
        rangeEnd: Int64,
        writer: RandomAccessStagingFile,
        onBytes: @escaping @Sendable (Int64) async -> Void
    ) async throws {
        var req = URLRequest(url: currentURL)
        req.setValue("bytes=\(rangeStart)-\(rangeEnd)", forHTTPHeaderField: "Range")
        applyBrowserHeaders(to: &req)
        let (bytes, response) = try await session.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw BoostError.badHTTPStatus(http.statusCode)
        }

        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var writeOffset = rangeStart

        for try await byte in bytes {
            if isCancelled { throw BoostError.cancelled }
            buffer.append(byte)
            if buffer.count >= 65_536 {
                try writer.write(buffer, at: writeOffset)
                writeOffset += Int64(buffer.count)
                await onBytes(Int64(buffer.count))
                buffer.removeAll(keepingCapacity: true)
            }
        }
        if !buffer.isEmpty {
            try writer.write(buffer, at: writeOffset)
            await onBytes(Int64(buffer.count))
        }
    }

    private func fetchChunkViaCellularNWConnection(
        chunkID: Int,
        rangeStart: Int64,
        rangeEnd: Int64,
        writer: RandomAccessStagingFile,
        onBytes: @escaping @Sendable (Int64) async -> Void
    ) async throws {
        var targetURL = currentURL
        for _ in 0..<4 {
            let redirectURL = try await fetchCellularRangeSingleHop(
                url: targetURL,
                chunkID: chunkID,
                rangeStart: rangeStart,
                rangeEnd: rangeEnd,
                writer: writer,
                onBytes: onBytes
            )
            if let next = redirectURL {
                targetURL = next
                continue
            }
            return
        }
        throw BoostError.cellularRedirectOrUnsupported
    }

    private func fetchCellularRangeSingleHop(
        url: URL,
        chunkID: Int,
        rangeStart: Int64,
        rangeEnd: Int64,
        writer: RandomAccessStagingFile,
        onBytes: @escaping @Sendable (Int64) async -> Void
    ) async throws -> URL? {
        guard let host = url.host else { throw BoostError.invalidURL }
        let isHTTPS = url.scheme?.lowercased() == "https"
        let portValue = url.port ?? (isHTTPS ? 443 : 80)
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(portValue)) else { throw BoostError.invalidURL }

        let params: NWParameters
        if isHTTPS {
            let tlsOptions = NWProtocolTLS.Options()
            sec_protocol_options_set_tls_server_name(tlsOptions.securityProtocolOptions, host)
            sec_protocol_options_add_tls_application_protocol(tlsOptions.securityProtocolOptions, "http/1.1")
            params = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        } else {
            params = NWParameters.tcp
        }
        params.requiredInterfaceType = .cellular
        params.prohibitExpensivePaths = false
        params.prohibitConstrainedPaths = false

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        let queue = DispatchQueue(label: "com.vntm.bolt.cell.\(chunkID)")

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let lock = NSLock()
            var resumed = false
            let timeoutItem = DispatchWorkItem {
                lock.lock()
                let already = resumed
                if !resumed { resumed = true }
                lock.unlock()
                if !already {
                    connection.cancel()
                    cont.resume(throwing: URLError(.timedOut))
                }
            }
            queue.asyncAfter(deadline: .now() + 10.0, execute: timeoutItem)

            connection.stateUpdateHandler = { state in
                lock.lock()
                guard !resumed else {
                    lock.unlock()
                    return
                }
                switch state {
                case .ready:
                    resumed = true
                    lock.unlock()
                    timeoutItem.cancel()
                    cont.resume()
                case .failed(let err):
                    resumed = true
                    lock.unlock()
                    timeoutItem.cancel()
                    cont.resume(throwing: err)
                case .cancelled:
                    resumed = true
                    lock.unlock()
                    timeoutItem.cancel()
                    cont.resume(throwing: BoostError.cancelled)
                default:
                    lock.unlock()
                }
            }
            connection.start(queue: queue)
        }
        defer { connection.cancel() }

        let pathWithQuery: String = {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                let p = comps.percentEncodedPath.isEmpty ? "/" : comps.percentEncodedPath
                if let q = comps.percentEncodedQuery, !q.isEmpty { return "\(p)?\(q)" }
                return p
            }
            let p = url.path(percentEncoded: true)
            return p.isEmpty ? "/" : p
        }()
        let hostHeader = url.port != nil ? "\(host):\(portValue)" : host
        var headerLines = [
            "GET \(pathWithQuery) HTTP/1.1",
            "Host: \(hostHeader)",
            "Range: bytes=\(rangeStart)-\(rangeEnd)",
            "User-Agent: \(userAgent)",
            "Accept: */*",
            "Accept-Encoding: identity"
        ]
        if let referrerURL, !referrerURL.isEmpty {
            headerLines.append("Referer: \(referrerURL)")
        }
        if let cookieHeader, !cookieHeader.isEmpty {
            headerLines.append("Cookie: \(cookieHeader)")
        }
        headerLines.append("Connection: close")
        let requestText = headerLines.joined(separator: "\r\n") + "\r\n\r\n"

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(requestText.utf8), completion: .contentProcessed { err in
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            })
        }

        var headerBuffer = Data()
        var parsedHeader = false
        var isChunkedTransfer = false
        var writeOffset = rangeStart
        var remainingExpected = max(0, rangeEnd - rangeStart + 1)

        var chunkDecoderBuffer = Data()
        func emitBodyData(_ raw: Data) async throws {
            guard !raw.isEmpty, remainingExpected > 0 else { return }
            if !isChunkedTransfer {
                let slice = raw.prefix(Int(remainingExpected))
                try writer.write(slice, at: writeOffset)
                writeOffset += Int64(slice.count)
                remainingExpected -= Int64(slice.count)
                await onBytes(Int64(slice.count))
                return
            }
            chunkDecoderBuffer.append(raw)
            while remainingExpected > 0 {
                guard let crlf = chunkDecoderBuffer.range(of: Data("\r\n".utf8)) else { break }
                let sizeData = chunkDecoderBuffer.subdata(in: 0..<crlf.lowerBound)
                let sizeHex = String(data: sizeData, encoding: .ascii)?
                    .components(separatedBy: ";").first?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard let chunkLen = Int(sizeHex, radix: 16) else { break }
                if chunkLen == 0 {
                    chunkDecoderBuffer.removeAll()
                    break
                }
                let dataStart = crlf.upperBound
                let neededEnd = dataStart + chunkLen + 2
                guard chunkDecoderBuffer.count >= neededEnd else { break }
                let payload = chunkDecoderBuffer.subdata(in: dataStart..<(dataStart + chunkLen))
                chunkDecoderBuffer.removeSubrange(0..<neededEnd)
                let slice = payload.prefix(Int(remainingExpected))
                try writer.write(slice, at: writeOffset)
                writeOffset += Int64(slice.count)
                remainingExpected -= Int64(slice.count)
                await onBytes(Int64(slice.count))
            }
        }

        while remainingExpected > 0 && !isCancelled {
            let (chunkData, isEOF) = try await receiveChunk(on: connection)
            if let chunkData, !chunkData.isEmpty {
                if !parsedHeader {
                    headerBuffer.append(chunkData)
                    if let sep = headerBuffer.range(of: Data("\r\n\r\n".utf8)) {
                        let headerData = headerBuffer.subdata(in: 0..<sep.lowerBound)
                        let headerText = String(data: headerData, encoding: .utf8) ?? String(data: headerData, encoding: .ascii) ?? ""
                        let lines = headerText.components(separatedBy: "\r\n")
                        let statusLine = lines.first ?? ""
                        let statusCode = Int(statusLine.split(separator: " ").dropFirst().first ?? "") ?? 0

                        if [301, 302, 303, 307, 308].contains(statusCode) {
                            if let locLine = lines.first(where: { $0.lowercased().hasPrefix("location:") }) {
                                let locVal = locLine.dropFirst("location:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                                if let nextURL = URL(string: locVal, relativeTo: url)?.absoluteURL {
                                    return nextURL
                                }
                            }
                            throw BoostError.cellularRedirectOrUnsupported
                        }

                        if statusCode != 206 && !(statusCode == 200 && rangeStart == 0) {
                            throw BoostError.cellularRedirectOrUnsupported
                        }

                        isChunkedTransfer = lines.contains {
                            $0.lowercased().hasPrefix("transfer-encoding:") && $0.lowercased().contains("chunked")
                        }
                        parsedHeader = true
                        let bodyRemainder = headerBuffer.subdata(in: sep.upperBound..<headerBuffer.count)
                        headerBuffer.removeAll()
                        try await emitBodyData(bodyRemainder)
                    }
                } else {
                    try await emitBodyData(chunkData)
                }
            }
            if isEOF { break }
        }

        if isCancelled { throw BoostError.cancelled }
        if remainingExpected > 0 { throw BoostError.cellularRedirectOrUnsupported }
        return nil
    }

    private func receiveChunk(on connection: NWConnection) async throws -> (Data?, Bool) {
        try await withCheckedThrowingContinuation { cont in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: (data, isComplete))
                }
            }
        }
    }

    // MARK: - Single-Stream Fallback (Resumable: No)

    private func runSingleStreamDownload(
        onProgress: @escaping @Sendable (BoostProgressSnapshot) async -> Void
    ) async throws {
        let writer = try RandomAccessStagingFile(url: stagingFileURL, preallocateBytes: totalBytes)
        defer { writer.close() }

        var attempts = 0
        while !isCancelled {
            do {
                var req = URLRequest(url: currentURL)
                applyBrowserHeaders(to: &req)
                let (bytes, response) = try await resilientSession.bytes(for: req)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw BoostError.badHTTPStatus(http.statusCode)
                }
                if totalBytes <= 0, response.expectedContentLength > 0 {
                    totalBytes = response.expectedContentLength
                }

                let isOnWifi = await MainActor.run { InterfaceAvailabilityMonitor.shared.wifiAvailable }
                let isCellOnly = await MainActor.run { !InterfaceAvailabilityMonitor.shared.wifiAvailable && InterfaceAvailabilityMonitor.shared.cellularAvailable }
                if isCellOnly {
                    activeCellCount = 1
                } else {
                    activeWifiCount = 1
                }
                defer {
                    activeWifiCount = 0
                    activeCellCount = 0
                }

                var buffer = Data()
                buffer.reserveCapacity(65_536)
                var offset: Int64 = 0

                for try await byte in bytes {
                    if isCancelled { throw BoostError.cancelled }
                    buffer.append(byte)
                    if buffer.count >= 65_536 {
                        try writer.write(buffer, at: offset)
                        offset += Int64(buffer.count)
                        if isCellOnly || !isOnWifi {
                            cellWindowBytes += Int64(buffer.count)
                        } else {
                            wifiWindowBytes += Int64(buffer.count)
                        }
                        buffer.removeAll(keepingCapacity: true)
                        let now = Date()
                        if now.timeIntervalSince(lastSampleTime) >= 0.35 {
                            let dt = max(0.1, now.timeIntervalSince(lastSampleTime))
                            wifiSpeed = Double(wifiWindowBytes) / dt
                            cellSpeed = Double(cellWindowBytes) / dt
                            wifiWindowBytes = 0
                            cellWindowBytes = 0
                            lastSampleTime = now
                            await onProgress(BoostProgressSnapshot(
                                totalBytes: totalBytes,
                                receivedBytes: offset,
                                wifiBytesPerSec: wifiSpeed,
                                cellularBytesPerSec: cellSpeed,
                                activeWifiConnections: activeWifiCount,
                                activeCellularConnections: activeCellCount,
                                supportsByteRanges: false,
                                eTag: eTag,
                                lastModified: lastModified,
                                chunks: [],
                                suggestedTitle: suggestedTitle
                            ))
                        }
                    }
                }
                if !buffer.isEmpty {
                    try writer.write(buffer, at: offset)
                    offset += Int64(buffer.count)
                }
                totalBytes = max(totalBytes, offset)
                return
            } catch {
                if isCancelled { throw BoostError.cancelled }
                attempts += 1
                if Self.isTransientNetworkError(error) && attempts < 6 {
                    await waitForConnectivityOrBackoff(attempt: attempts)
                    continue
                }
                throw error
            }
        }
    }

    // MARK: - Helpers

    private static func isTransientNetworkError(_ error: Error) -> Bool {
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut,
                 .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed:
                return true
            case .cancelled:
                return true
            default:
                break
            }
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            return [-1009, -1005, -1001, -1004, -1006, -1020, -999].contains(ns.code)
        }
        if ns.domain == NSPOSIXErrorDomain {
            return [53, 54, 57, 60, 32, 89].contains(ns.code) // ECONNABORTED, ECONNRESET, ENOTCONN, ETIMEDOUT, EPIPE, ECANCELED
        }
        if error is NWError {
            return true
        }
        return false
    }

    private func waitForConnectivityOrBackoff(attempt: Int) async {
        let maxWaitNs: UInt64 = UInt64(min(8, attempt * 2)) * 1_000_000_000
        let stepNs: UInt64 = 500_000_000
        var waited: UInt64 = 0
        while waited < maxWaitNs && !isCancelled {
            let online = await MainActor.run { InterfaceAvailabilityMonitor.shared.anyNetworkAvailable }
            if online && waited >= stepNs { return }
            try? await Task.sleep(nanoseconds: stepNs)
            waited += stepNs
        }
    }

    private func emitProgress(to handler: @escaping @Sendable (BoostProgressSnapshot) async -> Void) async {
        let now = Date()
        let dt = max(0.1, now.timeIntervalSince(lastSampleTime))
        wifiSpeed = Double(wifiWindowBytes) / dt
        cellSpeed = Double(cellWindowBytes) / dt
        wifiWindowBytes = 0
        cellWindowBytes = 0
        lastSampleTime = now

        let received = chunks.reduce(Int64(0)) { acc, chunk in
            acc + (chunk.isComplete ? chunk.totalLength : min(chunk.totalLength, chunk.downloaded))
        }

        let snap = BoostProgressSnapshot(
            totalBytes: totalBytes,
            receivedBytes: received,
            wifiBytesPerSec: wifiSpeed,
            cellularBytesPerSec: cellSpeed,
            activeWifiConnections: activeWifiCount,
            activeCellularConnections: activeCellCount,
            supportsByteRanges: supportsRanges,
            eTag: eTag,
            lastModified: lastModified,
            chunks: chunks,
            suggestedTitle: suggestedTitle
        )
        await handler(snap)
    }

    private func saveCheckpoint(force: Bool) {
        guard !chunks.isEmpty, totalBytes > 0 else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastCheckpointSaveTime) < 1.0 {
            return
        }
        lastCheckpointSaveTime = now
        let sig = SHA256Verifier.computeBoundarySignature(for: stagingFileURL)
        let ck = BoostCheckpoint(
            url: currentURL.absoluteString,
            totalBytes: totalBytes,
            eTag: eTag,
            lastModified: lastModified,
            boundarySignature: sig,
            chunks: chunks
        )
        if let data = try? JSONEncoder().encode(ck) {
            try? data.write(to: checkpointURL, options: .atomic)
        }
    }
}
