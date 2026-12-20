import Foundation
import CryptoKit

@main struct TestLink {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--guest") {
            var item = Entry(Practice.all[0])
            item.answers["event"] = "Апрель"
            let result = try await LocalLink.join(readLine()!,local:DiaryData(entries:[item]),loopbackTest:true)
            precondition(result.deleted.contains(UUID(uuidString:"16C34DA6-F0EC-449C-86CF-18B670F816EF")!))
            print("OK · Swift guest received a test diary")
            return
        }
        var old = Entry(Practice.all[0])
        old.answers["event"] = "Example"
        var newer = old
        newer.updated.addTimeInterval(60)
        newer.answers["event"] = "Изменено"
        var separate = Entry(Practice.all[2])
        separate.answers["task"] = "Другая запись"
        let removed = Entry(Practice.all[1])
        let source = DiaryData(entries:[old,removed])
        let peer = DiaryData(entries:[newer,separate],deleted:[removed.id])
        let expected = source.merged(with:peer)
        precondition(expected == peer.merged(with:source) && expected.entries.count == 2)
        precondition(expected.entries.first == newer && !expected.entries.contains(removed))
        let legacy = try DiaryData.read(JSONEncoder().encode([old]),allowLegacy:true)
        precondition(legacy.entries == [old])
        let key = SymmetricKey(size:.bits128)
        var packet = try LocalLink.encrypt(peer,key,LocalLink.inbound)
        precondition((try? LocalLink.decrypt(packet,key,LocalLink.outbound)) == nil)
        packet[14] ^= 1
        precondition((try? LocalLink.decrypt(packet,key,LocalLink.inbound)) == nil)
        precondition(!LocalLink.isLAN("8.8.8.8") && !LocalLink.isLAN("127.0.0.1") && LocalLink.isLAN("192.168.1.40"))
        var guest: Task<DiaryData,Error>?
        try await LocalLink.serve(ip:"127.0.0.1") { code in
            guest = Task { try await LocalLink.join(code,local:peer,loopbackTest:true) }
        } acceptData: { incoming in
            precondition(incoming == peer)
            return source.merged(with:incoming)
        }
        let received = try await guest!.value
        precondition(received == expected)
        print("OK · loopback, two-way merge, stale draft, tombstone, integrity, legacy import")
    }
}
