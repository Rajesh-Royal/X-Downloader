import Foundation

func testMedia(_ root: URL) throws {
    let valid = try PostLookup.validate("x.com/person/status/12345/video/1?ref=share")
    precondition(valid.first?.scheme == "https")
    for text in [
        "", "not a link", "https://x.com/person", "https://x.com/user/status/abc", "file:///tmp/a",
        "https://example.com:90000/",
    ] {
        precondition((try? PostLookup.validate(text)) == nil)
    }
    do {
        _ = try PostLookup.validate("https://example.org/file.txt\ninvalid")
        preconditionFailure("Should flag the invalid batch line")
    } catch { precondition(error.localizedDescription.hasPrefix("Line 2")) }
    for status in [401, 403, 404, 410, 429, 500, 503] {
        let reply = Data("{\"code\":\(status)}".utf8)
        do {
            _ = try PostLookup.parse(reply, id: "1")
            preconditionFailure("Failed post returned success")
        } catch { precondition(error.localizedDescription.contains("HTTP \(status)")) }
    }
    precondition(
        LookupFailure.network(URLError(.notConnectedToInternet), server: "test").message.contains("offline"))
    print("PASS paste validation, line numbers, status-specific errors and offline feedback")
    let id = "1234567891234567890"
    for address in [
        "https://x.com/person/status/\(id)/video/1?s=20",
        "https://twitter.com/person/status/\(id)/photo/2",
        "https://x.com/i/web/status/\(id)",
    ] {
        precondition(PostLookup.postID(URL(string: address)!) == id)
    }
    for address in [
        "https://x.com.evil.example/a/status/1", "https://x.com/a/status/notanid", "https://x.com/profile",
    ] {
        precondition(PostLookup.postID(URL(string: address)!) == nil)
    }
    let payload = """
        {"code":200,"status":{"id":"\(id)","author":{"screen_name":"demo"},"media":{"all":[
            {"type":"photo","url":"https://pbs.twimg.com/media/image.jpg?name=orig","width":800,"height":450},
            {"type":"video","url":"https://video.twimg.com/1920x1080/b.mp4","formats":[
                {"url":"https://video.twimg.com/640x360/a.mp4","bitrate":500},
                {"url":"https://video.twimg.com/1920x1080/b.mp4","bitrate":2800},
                {"url":"https://video.twimg.com/stream.m3u8"}]},
            {"type":"photo","url":"https://pbs.twimg.com.example/invalid.jpg"},
            {"type":"photo","url":"https://pbs.twimg.com/media/third.png"}
        ]}}}
        """
    var rows = try PostLookup.parse(Data(payload.utf8), id: id)
    precondition(rows.count == 3 && rows.allSatisfy(\.selected))
    precondition(rows[0].poster?.query == "name=small" && rows[0].current.url.query == "name=orig")
    precondition(rows[1].choices.count == 2 && rows[1].current.resolution == "1920 × 1080")
    rows[0].choices[0].length = 200
    rows[1].choices[0].length = 3000
    rows[1].choices[1].length = 700
    precondition(SelectionSummary(rows).total == 3200 && SelectionSummary(rows).unknown == 1)
    rows[2].selected = false
    rows[1].index = 1
    let summary = SelectionSummary(rows)
    precondition(summary.count == 2 && summary.total == 900 && summary.unknown == 0)
    let other = Attachment.direct(URL(string: "https://example.org/test.zip")!, name: "")
    let files = rows.filter(\.selected) + [other, other]
    let plan = SavePlan.make(files, root: root, sorted: true, queued: [])
    precondition(plan.map { $0.folder.lastPathComponent } == ["images", "videos", "other", "other"])
    precondition(plan[1].source.lastPathComponent == "a.mp4")
    precondition(plan.last?.name == "test (1).zip")
    precondition(plan.allSatisfy { !FileManager.default.fileExists(atPath: $0.folder.path) })
    precondition(SavePlan.make(files, root: root, sorted: false, queued: []).allSatisfy { $0.folder == root })
    let empty = Data("{\"code\":200,\"status\":{\"id\":\"\(id)\"}}".utf8)
    precondition((try? PostLookup.parse(empty, id: id)) == nil)
    precondition((try? PostLookup.parse(Data(payload.utf8), id: "123")) == nil)
    print("PASS X links, attachment selection, quality, sizes, duplicate names and folder plans")
}
