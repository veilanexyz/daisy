import Foundation
import CryptoKit

@main struct TestLink {
    @MainActor static func run(_ host: Vault, _ peer: Vault) async throws {
        var guest: Task<Void,Error>?
        try await LocalLink.serve(ip:"127.0.0.1",vault:host) { code in
            guest = Task { try await LocalLink.join(code,vault:peer,loopbackTest:true) }
        }
        try await guest!.value
    }
    static func pending(_ from: Vault, _ to: Vault) throws -> [String] {
        try from.page(after:to.cursor(from.device),peer:to.device).records
    }
    static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let peer = try Vault(legacy:dir.appendingPathComponent("guest.json"),testingKey:SymmetricKey(size:.bits256))
        var item = Entry(Practice.all.first { $0.id == .diary }!)
        item.answers["event"] = "Апрель"
        try peer.save(item)
        if CommandLine.arguments.contains("--guest") {
            try await LocalLink.join(readLine()!,vault:peer,loopbackTest:true)
            let data = try peer.page(after:0,peer:"test")
            precondition(data.records.contains("-16C34DA6-F0EC-449C-86CF-18B670F816EF"))
            print("OK · Swift guest received deletion")
            return
        }
        precondition(!LocalLink.isLAN("8.8.8.8") && !LocalLink.isLAN("127.0.0.1") && LocalLink.isLAN("192.168.1.40"))
        let sample = String(repeating:"Апрель",count:8000)
        let compressed = try Compression.pack(Data(sample.utf8))
        precondition(compressed.count < 1000 && (try? Compression.unpack(compressed)) == Data(sample.utf8))
        precondition((try? Compression.unpack(Data([255,255,255,255,0]))) == nil)
        var corrupt=compressed
        corrupt[6] ^= 1
        precondition((try? Compression.unpack(corrupt)) == nil)
        let file = dir.appendingPathComponent("host.json")
        var rows = [Entry]()
        for _ in 0..<100 {
            var e = Entry(item.practice)
            e.answers["event"] = sample
            e.finished = true
            rows.append(e)
        }
        var stale = item
        stale.updated.addTimeInterval(-120)
        stale.answers["event"] = "Старая"
        try JSONEncoder().encode(DiaryData(entries:rows+[stale])).write(to:file)
        let host = try Vault(legacy:file,testingKey:SymmetricKey(size:.bits256))
        let bytes = try Data(contentsOf:dir.appendingPathComponent("host.sqlite3")).count
        precondition(bytes < 1000000)
        print("Compressed DB: \(bytes) bytes for \(sample.utf8.count * 100) bytes of repetitive text")
        try await run(host,peer)
        precondition((try? host.count()) == 101 && (try? peer.count()) == 101)
        let result = try host.draft(item.kind)
        precondition(result?.answers == item.answers)
        try await run(host,peer)
        precondition((try? pending(host,peer)) == [] && (try? pending(peer,host)) == [])
        item.answers["event"] = "Май"
        try peer.save(item)
        try host.save(rows[0],remove:true)
        precondition((try? pending(host,peer).count) == 1 && (try? pending(peer,host).count) == 1)
        try await run(host,peer)
        let changed = try host.draft(item.kind)
        precondition(changed?.answers == item.answers && (try? peer.count()) == 100)
        print("OK · loopback, >9 MB, compressed pages, repeat with no entries, edit + deletion, stale draft")
    }
}
