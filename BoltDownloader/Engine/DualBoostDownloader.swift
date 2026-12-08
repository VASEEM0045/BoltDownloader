import Foundation
import Network

public final class InterfaceAvailabilityMonitor: ObservableObject {
    public static let shared = InterfaceAvailabilityMonitor()

    @Published public private(set) var wifiAvailable: Bool = false
    @Published public private(set) var cellularAvailable: Bool = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.vntm.bolt.pathmonitor")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.availableInterfaces.contains { $0.type == .wifi } && path.status == .satisfied
            let cell = path.availableInterfaces.contains { $0.type == .cellular } && path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.wifiAvailable = wifi
                self?.cellularAvailable = cell
            }
        }
        monitor.start(queue: queue)
    }
}

private struct BoostCheckpoint: Codable {
    let url: String
    let totalBytes: Int64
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
    private let wifiMaxStreams: Int
    private let cellularMaxStreams: Int

    private var chunks: [ChunkProgressRecord] = []
    private var totalBytes: Int64 = 0
    private var supportsRanges: Bool = false
    private var suggestedTitle: String
    private var isCancelled = false

    private var wifiWindowBytes: Int64 = 0
    private var cellWindowBytes: Int64 = 0
    private var lastSampleTime = Date()
    private var wifiSpeed: Double = 0
    private var cellSpeed: Double = 0
    private var activeWifiCount = 0
    private var activeCellCount = 0

    private lazy var wifiSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.allowsCellularAccess = !boostEnabled
        cfg.allowsExpensiveNetworkAccess = !boostEnabled
        cfg.allowsConstrainedNetworkAccess = true
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 3600
        return URLSession(configuration: cfg)
    }()

    public init(
        id: UUID,
        url: URL,
        suggestedTitle: String,
        boostEnabled: Bool,
        wifiMaxStreams: Int,
        cellularMaxStreams: Int
    ) {
        self.id = id
        self.currentURL = url
        self.suggestedTitle = suggestedTitle
        self.boostEnabled = boostEnabled
        self.wifiMaxStreams = wifiMaxStreams
        self.cellularMaxStreams = cellularMaxStreams
        self.stagingFileURL = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).boltpart")
        self.checkpointURL = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).boltmeta")
    }

    public func cancel() {
        isCancelled = true
        wifiSession.invalidateAndCancel()
        saveCheckpoint()
    }

    public func run(
        onProgress: @escaping @Sendable (BoostProgressSnapshot) async -> Void
    ) async throws -> (stagedURL: URL, finalFilename: String, totalBytes: Int64) {
        isCancelled = false

        let probe = try await probeServer(url: currentURL)
        self.currentURL = probe.resolvedURL
        self.totalBytes = probe.totalBytes
        self.supportsRanges = probe.supportsRanges
        if !probe.filename.isEmpty {
            self.suggestedTitle = probe.filename
        }

        if probe.supportsRanges && probe.totalBytes > 512_000 {
            try await runMultiPathRangeDownload(onProgress: onProgress)
        } else {
            try await runSingleStreamDownload(onProgress: onProgress)
        }

        try? FileManager.default.removeItem(at: checkpointURL)
        return (stagingFileURL, suggestedTitle, totalBytes)
    }

    // MARK: - Probe

    private struct ProbeResult {
        let resolvedURL: URL
        let totalBytes: Int64
        let supportsRanges: Bool
        let filename: String
    }

    private func probeServer(url: URL) async throws -> ProbeResult {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 15

        let (_, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
            let resolved = http.url ?? url
            let len = http.expectedContentLength > 0 ? http.expectedContentLength : 0
            let acceptRanges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
            let name = Self.extractFilename(from: http, fallbackURL: resolved)
            if len > 0 {
                return ProbeResult(resolvedURL: resolved, totalBytes: len, supportsRanges: acceptRanges, filename: name)
            }
        }

        // Fallback byte-range 0-0 GET probe (many CDNs disable HEAD)
        var rangeReq = URLRequest(url: url)
        rangeReq.httpMethod = "GET"
        rangeReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        rangeReq.timeoutInterval = 15

        let (_, rResponse) = try await URLSession.shared.data(for: rangeReq)
        guard let rHttp = rResponse as? HTTPURLResponse else {
            throw BoostError.badHTTPStatus(-1)
        }
        guard (200..<300).contains(rHttp.statusCode) else {
            throw BoostError.badHTTPStatus(rHttp.statusCode)
        }
        let resolved = rHttp.url ?? url
        let name = Self.extractFilename(from: rHttp, fallbackURL: resolved)

        if rHttp.statusCode == 206,
           let contentRange = rHttp.value(forHTTPHeaderField: "Content-Range"),
           let totalStr = contentRange.split(separator: "/").last,
           let total = Int64(totalStr) {
            return ProbeResult(resolvedURL: resolved, totalBytes: total, supportsRanges: true, filename: name)
        }

        let len = rHttp.expectedContentLength > 0 ? rHttp.expectedContentLength : 0
        return ProbeResult(resolvedURL: resolved, totalBytes: len, supportsRanges: false, filename: name)
    }

    private static func extractFilename(from http: HTTPURLResponse, fallbackURL: URL) -> String {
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

    // MARK: - Multi-Path Dual-Radio Scheduler

    private func runMultiPathRangeDownload(
        onProgress: @escaping @Sendable (BoostProgressSnapshot) async -> Void
    ) async throws {
        restoreOrBuildChunks()
        let writer = try RandomAccessStagingFile(url: stagingFileURL, preallocateBytes: totalBytes)
        defer { writer.close() }

        let telemetryTask = Task {
            while !Task.isCancelled && !isCancelled {
                try? await Task.sleep(nanoseconds: 350_000_000)
                await emitProgress(to: onProgress)
            }
        }
        defer { telemetryTask.cancel() }

        let cellAvail = await MainActor.run { InterfaceAvailabilityMonitor.shared.cellularAvailable }
        let scheme = currentURL.scheme?.lowercased()
        let useCell = boostEnabled && cellAvail && (scheme == "https" || scheme == "http")
        let wifiWorkers = max(1, wifiMaxStreams)
        let cellWorkers = useCell ? max(1, cellularMaxStreams) : 0

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<wifiWorkers {
                group.addTask {
                    try await self.workerLoop(lane: .wifiActive, writer: writer)
                }
            }
            for _ in 0..<cellWorkers {
                group.addTask {
                    try await self.workerLoop(lane: .cellularActive, writer: writer)
                }
            }
            try await group.waitForAll()
        }

        if isCancelled {
            saveCheckpoint()
            throw BoostError.cancelled
        }

        await emitProgress(to: onProgress)
    }

    private func restoreOrBuildChunks() {
        if let data = try? Data(contentsOf: checkpointURL),
           let ck = try? JSONDecoder().decode(BoostCheckpoint.self, from: data),
           ck.totalBytes == totalBytes,
           FileManager.default.fileExists(atPath: stagingFileURL.path),
           (ck.boundarySignature == nil || ck.boundarySignature == SHA256Verifier.computeBoundarySignature(for: stagingFileURL)) {
            self.chunks = ck.chunks.map { rec in
                var mutable = rec
                if !mutable.isComplete {
                    mutable.state = .pending
                    mutable.downloaded = 0
                }
                return mutable
            }
            return
        }

        let targetCount: Int64 = 64
        let rawChunk = max(512 * 1024, (totalBytes + targetCount - 1) / targetCount)
        let alignedChunk = ((rawChunk + 65_535) / 65_536) * 65_536
        var built: [ChunkProgressRecord] = []
        var offset: Int64 = 0
        var idx = 0
        while offset < totalBytes {
            let end = min(totalBytes - 1, offset + alignedChunk - 1)
            built.append(ChunkProgressRecord(id: idx, start: offset, end: end))
            offset = end + 1
            idx += 1
        }
        self.chunks = built
    }

    private func nextPendingChunkIndex(for lane: ChunkLaneState) -> Int? {
        if let idx = chunks.firstIndex(where: { $0.state == .pending }) {
            chunks[idx].state = lane
            chunks[idx].downloaded = 0
            return idx
        }
        return nil
    }

    private func markChunkProgress(index: Int, deltaBytes: Int64, lane: ChunkLaneState) {
        guard chunks.indices.contains(index) else { return }
        chunks[index].downloaded += deltaBytes
        if lane == .wifiActive {
            wifiWindowBytes += deltaBytes
        } else {
            cellWindowBytes += deltaBytes
        }
    }

    private func finishChunk(index: Int) {
        guard chunks.indices.contains(index) else { return }
        chunks[index].downloaded = chunks[index].totalLength
        chunks[index].state = .completed
        saveCheckpoint()
    }

    private func requeueChunk(index: Int) {
        guard chunks.indices.contains(index) else { return }
        chunks[index].downloaded = 0
        chunks[index].state = .pending
    }

    private func workerLoop(lane: ChunkLaneState, writer: RandomAccessStagingFile) async throws {
        while !isCancelled {
            guard let idx = nextPendingChunkIndex(for: lane) else {
                return
            }
            let chunk = chunks[idx]
            if lane == .wifiActive { activeWifiCount += 1 } else { activeCellCount += 1 }

            do {
                if lane == .wifiActive {
                    try await fetchChunkViaURLSession(chunk: chunk, writer: writer) { delta in
                        await self.markChunkProgress(index: idx, deltaBytes: delta, lane: .wifiActive)
                    }
                } else {
                    try await fetchChunkViaCellularNWConnection(chunk: chunk, writer: writer) { delta in
                        await self.markChunkProgress(index: idx, deltaBytes: delta, lane: .cellularActive)
                    }
                }
                finishChunk(index: idx)
            } catch {
                requeueChunk(index: idx)
                if lane == .wifiActive { activeWifiCount = max(0, activeWifiCount - 1) } else { activeCellCount = max(0, activeCellCount - 1) }
                if isCancelled { throw BoostError.cancelled }
                if lane == .cellularActive {
                    // Yield cellular worker if cellular fails/redirects so Wi-Fi finishes cleanly
                    return
                }
                throw error
            }

            if lane == .wifiActive { activeWifiCount = max(0, activeWifiCount - 1) } else { activeCellCount = max(0, activeCellCount - 1) }
        }
    }

    private func fetchChunkViaURLSession(
        chunk: ChunkProgressRecord,
        writer: RandomAccessStagingFile,
        onBytes: @escaping @Sendable (Int64) async -> Void
    ) async throws {
        var req = URLRequest(url: currentURL)
        req.setValue("bytes=\(chunk.start)-\(chunk.end)", forHTTPHeaderField: "Range")
        let (bytes, response) = try await wifiSession.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw BoostError.badHTTPStatus(http.statusCode)
        }

        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var writeOffset = chunk.start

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
        chunk: ChunkProgressRecord,
        writer: RandomAccessStagingFile,
        onBytes: @escaping @Sendable (Int64) async -> Void
    ) async throws {
        guard let host = currentURL.host else { throw BoostError.invalidURL }
        let isHTTPS = currentURL.scheme?.lowercased() == "https"
        let portValue = currentURL.port ?? (isHTTPS ? 443 : 80)
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(portValue)) else { throw BoostError.invalidURL }

        let params: NWParameters
        if isHTTPS {
            let tls = NWProtocolTLS.Options()
            params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        } else {
            params = NWParameters.tcp
        }
        params.requiredInterfaceType = .cellular
        params.prohibitExpensivePaths = false

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        let queue = DispatchQueue(label: "com.vntm.bolt.cell.\(chunk.id)")

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var resumed = false
            connection.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    cont.resume()
                case .failed(let err):
                    resumed = true
                    cont.resume(throwing: err)
                case .cancelled:
                    resumed = true
                    cont.resume(throwing: BoostError.cancelled)
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
        defer { connection.cancel() }

        let pathWithQuery: String = {
            let p = currentURL.path.isEmpty ? "/" : currentURL.path
            if let q = currentURL.query, !q.isEmpty { return "\(p)?\(q)" }
            return p
        }()
        let hostHeader = currentURL.port != nil ? "\(host):\(portValue)" : host
        let requestText =
            "GET \(pathWithQuery) HTTP/1.1\r\n" +
            "Host: \(hostHeader)\r\n" +
            "Range: bytes=\(chunk.start)-\(chunk.end)\r\n" +
            "User-Agent: BoltDownloader/1.0\r\n" +
            "Accept: */*\r\n" +
            "Connection: close\r\n\r\n"

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(requestText.utf8), completion: .contentProcessed { err in
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            })
        }

        var headerBuffer = Data()
        var parsedHeader = false
        var writeOffset = chunk.start
        var remainingExpected = chunk.totalLength

        while remainingExpected > 0 && !isCancelled {
            let (chunkData, isEOF) = try await receiveChunk(on: connection)
            if let chunkData, !chunkData.isEmpty {
                if !parsedHeader {
                    headerBuffer.append(chunkData)
                    if let sep = headerBuffer.range(of: Data("\r\n\r\n".utf8)) {
                        let headerData = headerBuffer.subdata(in: 0..<sep.lowerBound)
                        let statusLine = String(data: headerData, encoding: .utf8)?.components(separatedBy: "\r\n").first ?? ""
                        if !statusLine.contains("206") {
                            throw BoostError.cellularRedirectOrUnsupported
                        }
                        parsedHeader = true
                        let bodyRemainder = headerBuffer.subdata(in: sep.upperBound..<headerBuffer.count)
                        headerBuffer.removeAll()
                        if !bodyRemainder.isEmpty {
                            let slice = bodyRemainder.prefix(Int(remainingExpected))
                            try writer.write(slice, at: writeOffset)
                            writeOffset += Int64(slice.count)
                            remainingExpected -= Int64(slice.count)
                            await onBytes(Int64(slice.count))
                        }
                    }
                } else {
                    let slice = chunkData.prefix(Int(remainingExpected))
                    try writer.write(slice, at: writeOffset)
                    writeOffset += Int64(slice.count)
                    remainingExpected -= Int64(slice.count)
                    await onBytes(Int64(slice.count))
                }
            }
            if isEOF { break }
        }

        if isCancelled { throw BoostError.cancelled }
        if remainingExpected > 0 { throw BoostError.cellularRedirectOrUnsupported }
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

    // MARK: - Single-Stream Fallback (Servers without Accept-Ranges)

    private func runSingleStreamDownload(
        onProgress: @escaping @Sendable (BoostProgressSnapshot) async -> Void
    ) async throws {
        let writer = try RandomAccessStagingFile(url: stagingFileURL, preallocateBytes: totalBytes)
        defer { writer.close() }

        let req = URLRequest(url: currentURL)
        let (bytes, response) = try await wifiSession.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw BoostError.badHTTPStatus(http.statusCode)
        }
        if totalBytes <= 0, response.expectedContentLength > 0 {
            totalBytes = response.expectedContentLength
        }

        activeWifiCount = 1
        defer { activeWifiCount = 0 }

        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var offset: Int64 = 0

        for try await byte in bytes {
            if isCancelled { throw BoostError.cancelled }
            buffer.append(byte)
            if buffer.count >= 65_536 {
                try writer.write(buffer, at: offset)
                offset += Int64(buffer.count)
                wifiWindowBytes += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                let now = Date()
                if now.timeIntervalSince(lastSampleTime) >= 0.35 {
                    let dt = max(0.1, now.timeIntervalSince(lastSampleTime))
                    wifiSpeed = Double(wifiWindowBytes) / dt
                    wifiWindowBytes = 0
                    lastSampleTime = now
                    await onProgress(BoostProgressSnapshot(
                        totalBytes: totalBytes,
                        receivedBytes: offset,
                        wifiBytesPerSec: wifiSpeed,
                        cellularBytesPerSec: 0,
                        activeWifiConnections: 1,
                        activeCellularConnections: 0,
                        supportsByteRanges: false,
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
            chunks: chunks,
            suggestedTitle: suggestedTitle
        )
        await handler(snap)
    }

    private func saveCheckpoint() {
        guard !chunks.isEmpty, totalBytes > 0 else { return }
        let sig = SHA256Verifier.computeBoundarySignature(for: stagingFileURL)
        let ck = BoostCheckpoint(url: currentURL.absoluteString, totalBytes: totalBytes, boundarySignature: sig, chunks: chunks)
        if let data = try? JSONEncoder().encode(ck) {
            try? data.write(to: checkpointURL, options: .atomic)
        }
    }
}
