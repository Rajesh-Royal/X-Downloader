import Foundation
import UniformTypeIdentifiers

enum FileKind: String {
    case videos, images, other

    static func classify(_ url: URL, mime: String? = nil) -> Self {
        let type = mime.flatMap { UTType(mimeType: $0) } ?? UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .movie) == true || mime?.hasPrefix("video/") == true { return .videos }
        if type?.conforms(to: .image) == true || mime?.hasPrefix("image/") == true { return .images }
        return .other
    }

    func folder(in root: URL, sorted: Bool) -> URL {
        sorted ? root.appendingPathComponent(rawValue, isDirectory: true) : root
    }
}

struct MediaChoice {
    let url: URL
    let resolution: String
    var length: Int64?
    var problem: String?
}

struct Attachment: Identifiable {
    let id = UUID()
    var name: String
    var kind: FileKind
    var choices: [MediaChoice]
    var poster: URL?
    var thumbnail: Data?
    var duration: Int?
    var author: String?
    var selected = true
    var index = 0
    var current: MediaChoice { choices[index] }
    var typeLabel: String {
        let ext = current.url.pathExtension.uppercased()
        return ext.isEmpty || ext.count > 8 ? "FILE" : ext
    }
    var metadata: String {
        var fields = [typeLabel]
        if !current.resolution.isEmpty { fields.append(current.resolution) }
        if let seconds = duration {
            fields.append(String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60))
        }
        return fields.joined(separator: "  ·  ")
    }
    static func direct(_ url: URL, name: String) -> Attachment {
        let kind = FileKind.classify(url)
        return Attachment(
            name: Item.filename(name.isEmpty ? url.lastPathComponent : name),
            kind: kind, choices: [MediaChoice(url: url, resolution: "")],
            poster: kind == .images ? PostLookup.thumbnail(url) : nil)
    }
}

struct SelectionSummary {
    var count = 0
    var total: Int64 = 0
    var unknown = 0
    init(_ rows: [Attachment]) {
        for item in rows where item.selected {
            count += 1
            if let size = item.current.length, size <= Int64.max - total { total += size } else { unknown += 1 }
        }
    }
    var label: String {
        if count == 0 { return "Nothing selected" }
        if unknown == count { return "Size unknown" }
        let bytes = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        return unknown == 0 ? bytes : "\(bytes) + \(unknown) unknown"
    }
}

struct LookupFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
    static func http(_ status: Int, post: Bool) -> Self {
        let server = post ? "The post lookup service" : "The file server"
        let reason: String
        switch status {
        case 401: reason = "\(server) requires sign-in. Use a public link."
        case 403: reason = "\(server) refused access. Check that the link is public and hasn’t expired."
        case 404:
            reason =
                post
                ? "Post not found. It may have been deleted or made private. Check the link."
                : "File not found. Copy a fresh link from the source."
        case 410: reason = "This link is no longer available. Copy a fresh one."
        case 429: reason = "\(server) is limiting requests. Wait a minute, then try again."
        case 451: reason = "\(server) says this content is restricted for legal reasons."
        case 500...599: reason = "\(server) is having trouble. Try again in a few minutes."
        default: reason = "\(server) couldn’t process the link. Check it and try again."
        }
        return Self("\(reason) (HTTP \(status))")
    }
    static func network(_ error: Error, server: String) -> Self {
        guard let issue = error as? URLError else { return Self(error.localizedDescription) }
        switch issue.code {
        case .notConnectedToInternet: return Self("You appear to be offline. Reconnect and try again.")
        case .timedOut: return Self("\(server) took too long to respond. Try again.")
        case .cannotFindHost, .dnsLookupFailed:
            return Self("Couldn’t find \(server). Check the address and your internet connection.")
        case .cannotConnectToHost:
            return Self("Couldn’t connect to \(server). The server may be offline or refusing connections.")
        case .networkConnectionLost: return Self("The connection to \(server) was interrupted. Try again.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
            .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return Self(
                "Couldn’t verify the secure connection to \(server). Check the address and try again later.")
        case .httpTooManyRedirects: return Self("This link keeps redirecting. Copy a fresh direct link.")
        default: return Self("\(server) • \(issue.localizedDescription)")
        }
    }
}

// Keep post discovery separate from the download queue. Only public status IDs go to FxTwitter.
enum PostLookup {
    private static let hosts = Set([
        "x.com", "www.x.com", "mobile.x.com", "twitter.com", "mobile.twitter.com", "www.twitter.com",
    ])
    static func isX(_ url: URL) -> Bool { hosts.contains(url.host?.lowercased() ?? "") }
    static func validate(_ input: String) throws -> [URL] {
        let lines = input.split(whereSeparator: { $0.isNewline }).map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { throw LookupFailure("Copy an X post or direct file link and paste it here.") }
        return try lines.enumerated().map { index, line in
            let prefix = lines.count > 1 ? "Line \(index+1) • " : ""
            var text = line
            if let head = line.split(separator: "/").first, hosts.contains(head.lowercased()) {
                text = "https://" + line
            }
            guard !text.contains(where: { $0.isWhitespace }), let url = Item.parse(text),
                let host = url.host, !host.contains(".."), !host.hasPrefix("."),
                (1...65535).contains(url.port ?? 443)
            else {
                throw LookupFailure(
                    prefix + "That’s not a valid link. Paste the full https:// address, one link per line.")
            }
            if isX(url) && postID(url) == nil {
                throw LookupFailure(
                    prefix
                        + "This X link doesn’t identify a post. Open the post and choose Share → Copy link. The URL should contain /status/ followed by a number."
                )
            }
            return url
        }
    }

    static func postID(_ url: URL) -> String? {
        guard isX(url) else { return nil }
        let parts = url.path.split(separator: "/")
        guard let pos = parts.firstIndex(where: { $0 == "status" || $0 == "statuses" }),
            pos + 1 < parts.count
        else { return nil }
        let id = parts[pos + 1]
        guard (1...20).contains(id.count), id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return String(id)
    }

    private static func trusted(_ input: String?, on host: String) -> URL? {
        guard let input, let url = Item.parse(input), url.scheme == "https",
            url.host?.lowercased() == host, url.port == nil
        else { return nil }
        return url
    }
    static func thumbnail(_ url: URL?) -> URL? {
        guard let photo = trusted(url?.absoluteString, on: "pbs.twimg.com"),
            var parts = URLComponents(url: photo, resolvingAgainstBaseURL: false)
        else { return nil }
        var query = parts.queryItems?.filter { $0.name == "format" } ?? []
        query.append(URLQueryItem(name: "name", value: "small"))
        parts.queryItems = query
        return parts.url
    }

    private struct Response: Decodable {
        struct Post: Decodable {
            struct User: Decodable { var screen_name: String? }
            struct Media: Decodable { var all: [Entry]? }
            var id: String
            var author: User?
            var media: Media?
        }
        struct Entry: Decodable {
            struct Format: Decodable {
                var url: String
                var bitrate: Int?
            }
            var type: String
            var url: String?
            var width: Int?
            var height: Int?
            var duration: Double?
            var thumbnail_url: String?
            var formats: [Format]?
        }
        var code: Int
        var status: Post?
    }

    static func parse(_ data: Data, id: String) throws -> [Attachment] {
        guard let payload = try? JSONDecoder().decode(Response.self, from: data) else {
            throw LookupFailure("The post service returned an unreadable response. Please try again later.")
        }
        guard payload.code == 200 else { throw LookupFailure.http(payload.code, post: true) }
        guard let post = payload.status, post.id == id else {
            throw LookupFailure(
                "The lookup service didn’t return the requested post. Confirm the link and try again.")
        }
        let handle = post.author?.screen_name ?? "x"
        var files: [Attachment] = []
        for (offset, entry) in (post.media?.all ?? []).enumerated() {
            let size: String
            if let w = entry.width, let h = entry.height { size = "\(w) × \(h)" } else { size = "" }
            let base = "\(handle)-\(id)-\(offset+1)"
            if entry.type == "photo", let url = trusted(entry.url, on: "pbs.twimg.com") {
                let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
                files.append(
                    Attachment(
                        name: Item.filename("\(base).\(ext)"), kind: .images,
                        choices: [MediaChoice(url: url, resolution: size)], poster: thumbnail(url), author: handle)
                )
            } else if ["video", "gif", "animated_gif"].contains(entry.type) {
                let formats = (entry.formats ?? []).sorted { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) }
                var options: [MediaChoice] = []
                let links = formats.map(\.url) + [entry.url].compactMap { $0 }
                for link in links {
                    guard let video = trusted(link, on: "video.twimg.com"),
                        video.pathExtension.lowercased() == "mp4",
                        !options.contains(where: { $0.url == video })
                    else { continue }
                    let dimensions = video.pathComponents.compactMap { part -> String? in
                        let wh = part.components(separatedBy: "x")
                        guard wh.count == 2, Int(wh[0]) != nil, Int(wh[1]) != nil else { return nil }
                        return wh.joined(separator: " × ")
                    }.first
                    options.append(
                        MediaChoice(url: video, resolution: dimensions ?? (options.isEmpty ? size : "")))
                }
                guard !options.isEmpty else { continue }
                let duration = entry.duration.flatMap { (0...1e8).contains($0) ? Int($0.rounded()) : nil }
                files.append(
                    Attachment(
                        name: Item.filename("\(base).mp4"), kind: .videos, choices: options,
                        poster: thumbnail(trusted(entry.thumbnail_url, on: "pbs.twimg.com")), duration: duration,
                        author: handle))
            }
        }
        if files.isEmpty { throw LookupFailure("This post has no downloadable photos or MP4 videos.") }
        return files
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 6
        config.httpAdditionalHeaders = [
            "User-Agent": "X-Downloader/1.1 (+https://github.com/Rajesh-Royal/X-Downloader)"
        ]
        return URLSession(configuration: config)
    }()

    static func fetch(_ url: URL) async throws -> [Attachment] {
        guard let id = postID(url) else {
            throw LookupFailure("Paste an X post URL containing /status/ and its post number.")
        }
        let endpoint = URL(string: "https://api.fxtwitter.com/2/status/\(id)")!
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(from: endpoint) } catch {
            throw LookupFailure.network(error, server: "FxTwitter")
        }
        guard let http = response as? HTTPURLResponse else { throw LookupFailure("No response from FxTwitter.") }
        guard http.statusCode == 200 else { throw LookupFailure.http(http.statusCode, post: true) }
        return try parse(data, id: id)
    }

    private static func inspect(_ url: URL) async throws -> (Int64?, String?) {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LookupFailure("The file server didn’t send a readable response.")
        }
        // A server may allow normal downloads but not metadata requests.
        if http.statusCode == 405 || http.statusCode == 501 { return (nil, nil) }
        guard (200...299).contains(http.statusCode) else { throw LookupFailure.http(http.statusCode, post: false) }
        if http.mimeType == "text/html" && !["html", "htm"].contains(url.pathExtension.lowercased()) {
            throw LookupFailure(
                "This link opens a web page or sign-in screen. Copy the direct file link or a public X post instead."
            )
        }
        return (http.expectedContentLength < 0 ? nil : http.expectedContentLength, http.mimeType)
    }

    private static func preview(_ url: URL?) async -> Data? {
        guard let url, let (data, response) = try? await session.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType?.hasPrefix("image/") == true,
            data.count <= 5_000_000
        else { return nil }
        return data
    }

    static func details(_ original: [Attachment]) async -> [Attachment] {
        var result = original
        await withTaskGroup(of: (Int, Attachment).self) { group in
            for (i, item) in original.enumerated() {
                group.addTask {
                    var row = item
                    async let thumbnail = preview(item.poster)
                    await withTaskGroup(of: (Int, Int64?, String?, String?).self) { sizes in
                        for (j, option) in item.choices.enumerated() {
                            sizes.addTask {
                                do {
                                    let (length, mime) = try await inspect(option.url)
                                    return (j, length, mime, nil)
                                } catch {
                                    let failure = LookupFailure.network(
                                        error, server: option.url.host ?? "the file server")
                                    return (j, nil, nil, failure.message)
                                }
                            }
                        }
                        for await (j, length, mime, problem) in sizes {
                            row.choices[j].problem = problem
                            row.choices[j].length = length
                            if row.author == nil, let mime, mime != "application/octet-stream" {
                                row.kind = FileKind.classify(row.current.url, mime: mime)
                            }
                        }
                    }
                    row.thumbnail = await thumbnail
                    return (i, row)
                }
            }
            for await (i, item) in group { result[i] = item }
        }
        return result
    }
}

struct PlannedFile {
    let source: URL
    let folder: URL
    let name: String
    var path: URL { folder.appendingPathComponent(name) }
}

enum SavePlan {
    static var defaultFolder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("x-downloader", isDirectory: true)
    }

    static func make(_ items: [Attachment], root: URL, sorted: Bool, queued: [URL]) -> [PlannedFile] {
        var used = Set(queued.map { $0.standardizedFileURL.path.lowercased() })
        return items.map { item in
            let folder = item.kind.folder(in: root, sorted: sorted)
            let raw = Item.filename(item.name)
            let stem = (raw as NSString).deletingPathExtension
            let ext = (raw as NSString).pathExtension
            var name = raw
            var suffix = 0
            while true {
                let path = folder.appendingPathComponent(name).standardizedFileURL.path
                if !used.contains(path.lowercased()) && !FileManager.default.fileExists(atPath: path) {
                    if item.selected { used.insert(path.lowercased()) }
                    return PlannedFile(source: item.current.url, folder: folder, name: name)
                }
                suffix += 1
                name = "\(stem) (\(suffix))" + (ext.isEmpty ? "" : ".\(ext)")
            }
        }
    }
}
