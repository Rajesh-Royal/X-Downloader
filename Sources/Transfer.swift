import CoreServices
import CryptoKit
import Foundation

enum Phase: String, Codable {
    case queued = "Queued"
    case probing = "Connecting"
    case downloading = "Downloading"
    case paused = "Paused"
    case checking = "Verifying"
    case failed = "Failed"
    case done = "Complete"
    var active: Bool { self == .probing || self == .downloading || self == .checking }
}

struct Item: Codable, Identifiable {
    let id: UUID
    var source: URL
    var folder: URL
    var name: String
    let limit: Int
    // Older queue files omit the group and continue in the main queue.
    var group: String?
    var queueName: String { group ?? "Main" }
    var phase: Phase = .queued
    var validator = ""
    var length: Int64 = -1
    var block: Int64 = 0
    var offsets: [Int64] = []
    var retries = 0
    var notice = ""
    var hash = ""
    var finished: Date?
    var file: URL { folder.appendingPathComponent(name) }
    var partial: URL { folder.appendingPathComponent(".splitfetch-\(id).part") }
    var bytes: Int64 { offsets.reduce(0, +) }
    var fraction: Double { phase == .done ? 1 : length > 0 ? Double(bytes) / Double(length) : 0 }
    var ranged: Bool { block > 0 }
    func size(_ part: Int) -> Int64 { min(block, length - Int64(part) * block) }

    static func parse(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            !(url.host ?? "").isEmpty, url.user == nil, url.password == nil
        else { return nil }
        return url
    }
    static func filename(_ input: String) -> String {
        let illegal = CharacterSet.controlCharacters.union(.illegalCharacters)
            .union(
                CharacterSet(charactersIn: "/:\\\u{202A}\u{202B}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"))
        var result = input.components(separatedBy: illegal).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        while result.utf8.count > 210 { result.removeLast() }
        return result.isEmpty ? "Download" : result
    }
}

struct Snapshot: Identifiable {
    var item: Item
    var id: UUID { item.id }
    var speed: Double
    var rates: [Double]
    var connections: Int
    var log: URL
}

private final class Job {
    var item: Item
    let logFile: URL
    var handle: FileHandle?
    var lastBytes: Int64 = 0
    var rates: [Double] = []
    var speed = 0.0
    var pending: [Int: Date] = [:]
    var attempts: [Int: Int] = [:]
    var sessionID = UUID()
    init(_ item: Item, root: URL) {
        self.item = item
        logFile = root.appendingPathComponent("\(item.id).log")
    }
    func log(_ event: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date()))  \(event)\n"
        if !FileManager.default.fileExists(atPath: logFile.path) {
            FileManager.default.createFile(
                atPath: logFile.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let file = try? FileHandle(forWritingTo: logFile) else { return }
        defer { try? file.close() }
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: Data(line.utf8))
    }
}

private final class Request {
    let job: Job
    let task: URLSessionDataTask
    // -1 probes byte-range support, -2 streams the full response.
    var part: Int
    var start: Int64
    var end: Int64
    var last = Date()
    var warned = false
    var accepted = false
    init(_ job: Job, _ task: URLSessionDataTask, _ part: Int, _ start: Int64, _ end: Int64) {
        self.job = job
        self.task = task
        self.part = part
        self.start = start
        self.end = end
    }
}

// The manager, its timer and all URLSession delegate callbacks share one serial queue.
// File writes and checkpoint updates are ordered, even when response bodies interleave.
final class Manager: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lane = DispatchQueue(label: "app.splitfetch.transfers", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let root: URL
    private var jobs: [Job] = []
    private var limits: [String: Int] = [:]
    private var requests: [Int: Request] = [:]
    private var activity: NSObjectProtocol?
    private var previous = Date()
    private var lastSave = Date()
    private var lastLog = Date()
    private var stateError = ""
    private var publish: ([Snapshot], String) -> Void = { _, _ in }
    private var store: URL { root.appendingPathComponent("queue.json") }
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 16
        config.timeoutIntervalForRequest = 25
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.underlyingQueue = lane
        return URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }()

    init(directory: URL) throws {
        root = directory
        super.init()
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if FileManager.default.fileExists(atPath: store.path) {
            let records = try JSONDecoder().decode([Item].self, from: Data(contentsOf: store))
            jobs = records.map { item in
                let job = Job(item, root: root)
                if item.phase.active || item.phase == .queued {
                    job.item.phase = .paused
                    job.log("Paused on relaunch. Select Resume to continue.")
                }
                return job
            }
        }
    }

    func start(_ callback: @escaping ([Snapshot], String) -> Void) {
        lane.async {
            self.publish = callback
            let clock = DispatchSource.makeTimerSource(queue: self.lane)
            clock.schedule(deadline: .now(), repeating: .milliseconds(500))
            clock.setEventHandler { [weak manager = self] in manager?.tick() }
            self.timer = clock
            clock.resume()
            self.refresh()
        }
    }
    func shutdown() {
        lane.sync {
            timer?.cancel()
            for job in jobs where job.item.phase.active || job.item.phase == .queued {
                stop(job, .paused, "Paused at quit")
            }
            save()
            session.invalidateAndCancel()
            setAwake(false)
        }
    }
    func setLimits(_ limits: [String: Int]) {
        lane.async {
            self.limits = limits.mapValues { min(6, max(1, $0)) }
            self.schedule()
        }
    }

    func setPaused(_ pause: Bool, inQueue name: String) {
        lane.async {
            for job in self.jobs where job.item.queueName == name {
                if pause && [.queued, .probing, .downloading].contains(job.item.phase) {
                    self.stop(job, .paused, "Queue paused by user")
                } else if !pause && job.item.phase == .paused {
                    job.item.phase = .queued
                    job.log("Queue resumed")
                }
            }
            self.schedule()
        }
    }

    func add(
        _ source: URL, name: String, folder: URL, connections: Int, queue: String = "Main", held: Bool = false
    ) {
        guard Item.parse(source.absoluteString) != nil, folder.isFileURL else { return }
        lane.async {
            let item = Item(
                id: UUID(), source: source, folder: folder,
                name: Item.filename(name.isEmpty ? source.lastPathComponent : name),
                limit: max(1, min(connections, 16)), group: queue, phase: held ? .paused : .queued)
            let job = Job(item, root: self.root)
            self.jobs.append(job)
            if held { job.log("Added for later. Waiting for Resume.") }
            job.log("Queued from \(source.host ?? "unknown") • up to \(item.limit) parallel requests")
            self.schedule()
        }
    }
    func pause(_ id: UUID) {
        lane.async {
            guard let job = self.find(id), [.queued, .downloading, .probing].contains(job.item.phase) else {
                return
            }
            self.stop(job, .paused, "Paused by user")
            self.schedule()
        }
    }
    func resume(_ id: UUID) {
        lane.async {
            guard let job = self.find(id), [.paused, .failed].contains(job.item.phase) else { return }
            job.item.phase = .queued
            job.item.notice = ""
            job.log("Resume requested")
            self.schedule()
        }
    }
    func remove(_ id: UUID) {
        lane.async {
            guard let job = self.find(id), job.item.phase != .checking else { return }
            self.stop(job, .paused, "Removed")
            if FileManager.default.fileExists(atPath: job.item.partial.path) {
                do { try FileManager.default.removeItem(at: job.item.partial) } catch {
                    self.fail(job, "Could not remove partial data. \(error.localizedDescription)")
                    return
                }
            }
            try? FileManager.default.removeItem(at: job.logFile)
            self.jobs.removeAll { $0 === job }
            self.schedule()
        }
    }
    private func find(_ id: UUID) -> Job? { jobs.first { $0.item.id == id } }
    private func setAwake(_ needed: Bool) {
        if needed && activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .userInitiated], reason: "Downloading files")
        } else if !needed, let token = activity {
            ProcessInfo.processInfo.endActivity(token)
            activity = nil
        }
    }
    private func save() {
        do {
            try JSONEncoder().encode(jobs.map(\.item)).write(to: store, options: .atomic)
            stateError = ""
        } catch { stateError = "Could not save the queue. \(error.localizedDescription)" }
        lastSave = Date()
    }
    private func refresh() {
        publish(
            jobs.map { job in
                Snapshot(
                    item: job.item, speed: job.speed, rates: job.rates,
                    connections: requests.values.filter { $0.job === job }.count, log: job.logFile)
            }, stateError)
    }
    private func stop(_ job: Job, _ phase: Phase, _ message: String) {
        job.sessionID = UUID()
        for r in Array(requests.values) where r.job === job {
            requests.removeValue(forKey: r.task.taskIdentifier)
            r.task.cancel()
        }
        try? job.handle?.close()
        job.handle = nil
        job.pending.removeAll()
        job.attempts.removeAll()
        job.item.phase = phase
        job.item.notice = phase == .failed ? message : ""
        job.speed = 0
        job.log(message)
    }
    private func fail(_ job: Job, _ message: String) {
        stop(job, .failed, message)
        schedule()
    }
    private func schedule() {
        // Count each queue independently. A lowered limit takes effect as active files finish
        // so a non-resumable stream never loses progress when changing this preference.
        var running = [String: Int]()
        for job in jobs where job.item.phase.active {
            running[job.item.queueName, default: 0] += 1
        }
        for job in jobs where job.item.phase == .queued {
            let queue = job.item.queueName
            guard running[queue, default: 0] < (limits[queue] ?? 2) else { continue }
            running[queue, default: 0] += 1
            job.item.phase = .probing
            job.rates = []
            job.lastBytes = job.item.bytes
            job.log("Checking server and saved progress")
            send(job, -1)
        }
        setAwake(!running.isEmpty)
        save()
        refresh()
    }
    private func send(_ job: Job, _ index: Int) {
        var req = URLRequest(url: job.item.source)
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        var start: Int64 = 0
        var end: Int64 = 0
        if index >= 0 {
            let base = Int64(index) * job.item.block
            start = base + job.item.offsets[index]
            end = base + job.item.size(index) - 1
            req.setValue(job.item.validator, forHTTPHeaderField: "If-Range")
        }
        if index != -2 { req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: req)
        requests[task.taskIdentifier] = Request(job, task, index, start, end)
        job.log(index == -2 ? "GET single stream" : "GET bytes \(start)-\(end)")
        task.resume()
    }
    private func fill(_ job: Job) {
        guard job.item.phase == .downloading, job.item.ranged else { return }
        var busy = Set(requests.values.filter { $0.job === job }.map(\.part))
        for i in job.item.offsets.indices where busy.count < job.item.limit {
            if !busy.contains(i), job.pending[i] == nil, job.item.offsets[i] < job.item.size(i) {
                send(job, i)
                busy.insert(i)
            }
        }
        if busy.isEmpty && job.pending.isEmpty { verify(job) }
    }

    private func prepare(_ job: Job, length: Int64, validator: String) throws {
        let file = job.item.partial
        let existing = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        let canReuse =
            !validator.isEmpty && job.item.validator == validator && job.item.length == length
            && job.item.ranged && existing?.fileSize == Int(length)
        if existing == nil {
            let fd = Darwin.open(file.path, O_CREAT | O_EXCL | O_RDWR, 0o600)
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            job.handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        } else {
            guard existing?.isRegularFile == true, existing?.isSymbolicLink != true else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            let fd = Darwin.open(file.path, O_RDWR | O_NOFOLLOW)
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_nlink == 1, info.st_uid == getuid(),
                (info.st_mode & S_IFMT) == S_IFREG
            else {
                Darwin.close(fd)
                throw CocoaError(.fileWriteNoPermission)
            }
            job.handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        }
        if canReuse {
            job.log("Resuming verified source at \(job.item.bytes) saved bytes")
        } else {
            if job.item.bytes > 0 {
                job.log("Restarting. Source changed, partial file missing, or safe resume unavailable.")
            }
            job.item.offsets = [0]
            job.item.length = length
            job.item.validator = validator
            job.item.block = 0
            try job.handle?.truncate(atOffset: 0)
            if !validator.isEmpty {
                let slice = max(1, (length - 1) / Int64(job.item.limit) + 1)
                // Keep checkpoints bounded even for multi-terabyte files.
                let ceiling = max(16 * 1024 * 1024, (length - 1) / 4096 + 1)
                job.item.block = min(ceiling, max(256 * 1024, slice))
                job.item.offsets = Array(repeating: 0, count: Int((length - 1) / job.item.block + 1))
                try job.handle?.truncate(atOffset: UInt64(length))
            }
        }
        job.item.phase = .downloading
        job.lastBytes = job.item.bytes
        job.log(
            "Length \(length) • \(job.item.ranged ? "\(job.item.offsets.count) ranges" : "single stream, resume restarts from zero")"
        )
        save()
    }

    private func retry(_ r: Request, _ reason: String, minimum: TimeInterval = 0) {
        let job = r.job
        requests.removeValue(forKey: r.task.taskIdentifier)
        r.task.cancel()
        if r.part >= 0 && job.item.offsets[r.part] == job.item.size(r.part) {
            job.item.offsets[r.part] = 0
        }
        let count = (job.attempts[r.part] ?? 0) + 1
        guard count <= 5 else {
            fail(job, "\(reason). Retry limit reached.")
            return
        }
        if r.part == -2 {
            try? job.handle?.close()
            job.handle = nil
            job.item.phase = .probing
        }
        job.item.retries += 1
        job.attempts[r.part] = count
        let delay = max(minimum, pow(2, Double(count)))
        job.pending[r.part] = Date().addingTimeInterval(delay)
        job.item.notice = "\(reason) • retry in \(Int(delay))s"
        job.log("Request \(r.part) • \(job.item.notice)")
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let r = requests[task.taskIdentifier], let url = request.url, Item.parse(url.absoluteString) != nil,
            task.currentRequest?.url?.scheme?.lowercased() != "https" || url.scheme?.lowercased() == "https"
        else {
            completionHandler(nil)
            return
        }
        var next = request
        for key in ["Accept-Encoding", "Range", "If-Range"] {
            next.setValue(r.task.originalRequest?.value(forHTTPHeaderField: key), forHTTPHeaderField: key)
        }
        completionHandler(next)
    }

    func urlSession(
        _ session: URLSession, dataTask task: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        var disposition = URLSession.ResponseDisposition.cancel
        defer { completionHandler(disposition) }
        guard let r = requests[task.taskIdentifier], let http = response as? HTTPURLResponse else { return }
        let job = r.job
        let status = http.statusCode
        func field(_ name: String) -> String { http.value(forHTTPHeaderField: name) ?? "" }
        let range = field("Content-Range").lowercased()
        let etag = field("ETag")
        let validator = etag.hasPrefix("\"") && etag.hasSuffix("\"") ? etag : field("Last-Modified")
        if [408, 425, 429, 500, 502, 503, 504].contains(status) {
            let delay = min(86400, max(0, Int(field("Retry-After")) ?? 0))
            retry(r, LookupFailure.http(status, post: false).message, minimum: TimeInterval(delay))
            return
        }
        if r.part == -1 && [400, 416, 501].contains(status) {
            requests.removeValue(forKey: task.taskIdentifier)
            send(job, -2)
            return
        }
        guard status == 206 || status == 200 else {
            fail(job, LookupFailure.http(status, post: false).message)
            return
        }
        guard ["", "identity"].contains(field("Content-Encoding").lowercased()) else {
            fail(job, "Server encoded the response. A direct, uncompressed link is required.")
            return
        }
        do {
            if r.part == -1 && status == 206 {
                requests.removeValue(forKey: task.taskIdentifier)
                guard range.hasPrefix("bytes 0-0/"), let length = Int64(range.dropFirst(10)), length > 0 else {
                    fail(job, "Invalid byte range from server")
                    return
                }
                if validator.isEmpty {
                    job.log("No strong ETag or Last-Modified. Using a single request.")
                    send(job, -2)
                    return
                }
                try prepare(job, length: length, validator: validator)
                fill(job)
                return
            } else if r.part < 0 && status == 200 {
                r.part = -2
                try prepare(job, length: http.expectedContentLength, validator: "")
            } else {
                guard r.part >= 0, status == 206, range == "bytes \(r.start)-\(r.end)/\(job.item.length)",
                    validator == job.item.validator
                else {
                    job.item.validator = ""
                    fail(job, "The file changed or the server returned an incorrect range. Retry to start fresh.")
                    return
                }
            }
            r.accepted = true
            r.last = Date()
            disposition = .allow
        } catch { fail(job, "Cannot prepare destination. \(error.localizedDescription)") }
    }

    func urlSession(_ session: URLSession, dataTask task: URLSessionDataTask, didReceive data: Data) {
        guard let r = requests[task.taskIdentifier], r.accepted, let file = r.job.handle else { return }
        let job = r.job
        let i = max(0, r.part)
        let received = job.item.offsets[i]
        let size = r.part < 0 ? job.item.length : job.item.size(i)
        if size >= 0 && Int64(data.count) > size - received {
            job.item.validator = ""
            fail(job, "Server sent more data than requested")
            return
        }
        do {
            try file.seek(toOffset: UInt64(Int64(i) * job.item.block + received))
            try file.write(contentsOf: data)
            job.item.offsets[i] += Int64(data.count)
            r.last = Date()
            if r.warned {
                job.log("Request \(r.part) recovered")
                r.warned = false
                if job.pending.isEmpty { job.item.notice = "" }
            }
        } catch { fail(job, "Could not write file. \(error.localizedDescription)") }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let r = requests[task.taskIdentifier] else { return }
        let job = r.job
        if let error = error {
            retry(r, LookupFailure.network(error, server: job.item.source.host ?? "the file server").message)
            return
        }
        guard r.accepted else {
            fail(job, "No usable response")
            return
        }
        if r.part >= 0 && job.item.offsets[r.part] != job.item.size(r.part)
            || r.part == -2 && job.item.length >= 0 && job.item.bytes != job.item.length
        {
            retry(r, "Response ended early")
            return
        }
        requests.removeValue(forKey: task.taskIdentifier)
        if r.part == -2 {
            job.item.length = job.item.bytes
            verify(job)
        } else {
            job.log("Validated bytes \(r.start)-\(r.end)")
            fill(job)
        }
    }

    private func verify(_ job: Job) {
        job.item.phase = .checking
        job.item.notice = ""
        job.speed = 0
        do {
            try job.handle?.synchronize()
            try job.handle?.close()
            job.handle = nil
        } catch {
            fail(job, error.localizedDescription)
            return
        }
        save()
        refresh()
        let file = job.item.partial
        let expected = job.item.length
        let token = job.sessionID
        DispatchQueue.global(qos: .utility).async {
            let result = Result<String, Error> {
                let input = try FileHandle(forReadingFrom: file)
                defer { try? input.close() }
                var hash = SHA256()
                var count: Int64 = 0
                while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty {
                    hash.update(data: data)
                    count += Int64(data.count)
                }
                guard expected == count else { throw CocoaError(.fileReadCorruptFile) }
                return hash.finalize().map { String(format: "%02x", $0) }.joined()
            }
            self.lane.async {
                guard token == job.sessionID else { return }
                do {
                    let hash = try result.get()
                    var values = URLResourceValues()
                    values.quarantineProperties = [
                        kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
                        kLSQuarantineAgentNameKey as String: ProcessInfo.processInfo.processName,
                        kLSQuarantineTimeStampKey as String: Date(),
                    ]
                    var marked = file
                    try marked.setResourceValues(values)
                    let base = job.item.file.deletingPathExtension().lastPathComponent
                    let ext = job.item.file.pathExtension
                    var target = job.item.file
                    var suffix = 1
                    while renamex_np(file.path, target.path, UInt32(RENAME_EXCL)) != 0 {
                        guard errno == EEXIST else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
                        let name = "\(base) (\(suffix))" + (ext.isEmpty ? "" : ".\(ext)")
                        target = job.item.folder.appendingPathComponent(name)
                        suffix += 1
                    }
                    job.item.name = target.lastPathComponent
                    job.item.hash = hash
                    job.item.finished = Date()
                    // History needs only a host. Discard paths, signed parameters and fragments.
                    job.item.source =
                        URL(string: "https://\(job.item.source.host ?? "unknown")") ?? URL(
                            string: "https://unknown")!
                    self.stop(job, .done, "Complete • \(expected) bytes • SHA-256 \(hash)")
                    self.schedule()
                } catch { self.fail(job, "Verification or save failed. \(error.localizedDescription)") }
            }
        }
    }

    private func tick() {
        let now = Date()
        let elapsed = max(0.01, now.timeIntervalSince(previous))
        previous = now
        let active = jobs.filter { $0.item.phase.active }
        if active.isEmpty { return }
        for r in Array(requests.values) where requests[r.task.taskIdentifier] != nil {
            let stale = now.timeIntervalSince(r.last)
            if stale >= 20 {
                retry(r, "No data for 20 seconds")
            } else if stale >= 8 && !r.warned {
                r.warned = true
                r.job.item.notice = "No data for 8 seconds on one request"
                r.job.log("Stalled request \(r.part) • no data for 8 seconds")
            }
        }
        for job in active where job.item.phase.active {
            for (index, date) in job.pending where now >= date {
                job.pending.removeValue(forKey: index)
                if job.pending.isEmpty { job.item.notice = "" }
                send(job, index)
            }
            let bytes = job.item.bytes
            let rate = max(0, Double(bytes - job.lastBytes) / elapsed)
            job.lastBytes = bytes
            job.rates.append(rate)
            if job.rates.count > 60 { job.rates.removeFirst() }
            let window = job.rates.suffix(6)
            job.speed = job.item.phase == .downloading ? window.reduce(0, +) / Double(window.count) : 0
            if now.timeIntervalSince(lastLog) >= 5 {
                job.log(
                    "\(job.item.phase.rawValue) • \(bytes)/\(job.item.length) bytes • \(Int(job.speed)) B/s • \(job.item.retries) retries"
                )
            }
        }
        if now.timeIntervalSince(lastLog) >= 5 { lastLog = now }
        if now.timeIntervalSince(lastSave) >= 2 { save() }
        refresh()
    }
}
