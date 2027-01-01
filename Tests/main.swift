import CryptoKit
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let port = try String(contentsOf: root.appendingPathComponent("port"), encoding: .utf8)
let source = "http://127.0.0.1:\(port)/"
let expected = try Data(contentsOf: root.appendingPathComponent("expected"))
let store = root.appendingPathComponent("store")
let guardLock = NSLock()
var snapshots = [Snapshot]()
func start() throws -> Manager {
    let m = try Manager(directory: store)
    m.start { rows, error in
        precondition(error.isEmpty, error)
        guardLock.lock()
        snapshots = rows
        guardLock.unlock()
    }
    return m
}
func rows() -> [Snapshot] {
    guardLock.lock()
    defer { guardLock.unlock() }
    return snapshots
}
func until(_ condition: ([Snapshot]) -> Bool) {
    for _ in 0..<900 {
        let list = rows()
        precondition(list.filter { $0.item.phase.active }.count <= 2)
        if condition(list) { return }
        Thread.sleep(forTimeInterval: 0.05)
    }
    fatalError("Timeout: \(rows().map{($0.item.name,$0.item.phase,$0.item.notice,$0.item.bytes)})")
}
func add(_ name: String, _ filename: String? = nil) {
    manager.add(
        URL(string: source + name + "?key=private-test-token")!, name: filename ?? name, folder: root,
        connections: 4)
}
func check(_ row: Snapshot, _ data: Data) throws {
    let file = try Data(contentsOf: row.item.file)
    precondition(row.item.phase == .done && file == data)
    let log = try String(contentsOf: row.log, encoding: .utf8)
    precondition(!log.contains("private-test-token"))
    precondition(row.item.hash == SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    precondition(!FileManager.default.fileExists(atPath: row.item.partial.path))
    let attrs = try row.item.file.resourceValues(forKeys: [.quarantinePropertiesKey])
    precondition(attrs.quarantineProperties != nil, "Missing quarantine")
    print("PASS", row.item.name, "retries", row.item.retries)
}
precondition(Item.parse("file:///etc/hosts") == nil && Item.parse("https://user:pass@example.org") == nil)
precondition(!Item.filename("../../other:dir").contains("/"))
var manager = try start()
add("redirect")
add("change")
until {
    $0.count == 2 && $0.allSatisfy { $0.connections == 4 && $0.item.bytes > 0 && $0.item.bytes < $0.item.length }
}
let saved = rows()[0]
manager.pause(saved.id)
until { $0.first?.item.phase == .paused }
manager.shutdown()
try Data().write(to: root.appendingPathComponent("new-version"))
manager = try start()
until { $0.count == 2 && $0.allSatisfy { $0.item.phase == .paused } }
for row in rows() { manager.resume(row.id) }
until { $0.allSatisfy { $0.item.phase == .done } }
try check(rows()[0], expected)
try check(rows()[1], Data(expected.reversed()))
let log = try String(contentsOf: saved.log, encoding: .utf8)
precondition(log.contains("Resuming verified source"))
let examples = ["stream", "weak", "unknown", "retry", "truncated", "empty", "bad", "missing", "stall"]
for path in examples { add(path) }
add("stream", "stream")
until { $0.count == examples.count + 3 && $0.allSatisfy { [.done, .failed].contains($0.item.phase) } }
for row in rows().dropFirst(2) {
    if ["bad", "missing"].contains(row.item.name) {
        precondition(row.item.phase == .failed && !FileManager.default.fileExists(atPath: row.item.file.path))
        print("PASS correctly rejected", row.item.notice)
    } else {
        try check(row, row.item.name == "empty" ? Data() : expected)
        if ["stall", "retry", "truncated"].contains(row.item.name) { precondition(row.item.retries > 0) }
    }
}
precondition(rows().last?.item.name == "stream (1)")
let completed = rows()[0]
for row in rows() { manager.remove(row.id) }
until { $0.isEmpty }
precondition(FileManager.default.fileExists(atPath: completed.item.file.path))
manager.shutdown()
print("PASS history removal keeps completed files")
