import zlib
import Foundation
import Security
import CryptoKit
import SQLite3

enum VaultError: Error { case key, database, invalid, conflict, unavailable }

// Both disk and LAN use zlib with a bounded big-endian size prefix.
enum Compression {
    enum Error: Swift.Error { case invalid, size }
    static let limit = 8 * 1024 * 1024
    static func pack(_ data: Data) throws -> Data {
        guard (1...limit).contains(data.count) else { throw Error.size }
        var n = compressBound(UInt(data.count))
        var bytes = [UInt8](repeating:0,count:Int(n))
        let status = data.withUnsafeBytes {
            compress2(&bytes,&n,$0.bindMemory(to:UInt8.self).baseAddress,UInt(data.count),Z_DEFAULT_COMPRESSION)
        }
        guard status == Z_OK else { throw Error.invalid }
        var size = UInt32(data.count).bigEndian
        return Data(bytes:&size,count:4) + bytes.prefix(Int(n))
    }
    static func unpack(_ data: Data) throws -> Data {
        let size = data.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        guard data.count > 4, (1...limit).contains(size) else { throw Error.size }
        var bytes = [UInt8](repeating:0,count:size)
        var n = UInt(size)
        let rc = data.dropFirst(4).withUnsafeBytes {
            uncompress(&bytes,&n,$0.bindMemory(to:UInt8.self).baseAddress,UInt(data.count-4))
        }
        guard rc == Z_OK, n == size else { throw Error.invalid }
        return Data(bytes)
    }

    // A JSON object begins with "{". Byte 1 denotes compressed JSON.
    static func compact(_ data: Data) throws -> Data {
        guard (1024...limit).contains(data.count) else { return data }
        let packed = try pack(data)
        return packed.count+1 < data.count ? Data([1])+packed : data
    }
    static func expand(_ data: Data) throws -> Data {
        data.first == 1 ? try unpack(data.dropFirst()) : data
    }
}

private enum DeviceKey {
    static func load(create: Bool) throws -> SymmetricKey {
        let identity: [String:Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "org.daisyjournal.daisy",
            kSecAttrAccount as String: "journal.v2"
        ]
        var query = identity
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        guard status == errSecItemNotFound && create else { throw VaultError.key }
        var attrs = identity
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        attrs[kSecValueData as String] = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let add = SecItemAdd(attrs as CFDictionary, nil)
        guard add == errSecSuccess || add == errSecDuplicateItem else { throw VaultError.key }
        return try load(create: false)
    }
}

private final class SQL {
    let db: OpaquePointer
    init(_ url: URL) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let db = handle else { sqlite3_close(handle); throw VaultError.database }
        self.db = db
        sqlite3_busy_timeout(db, 4000)
    }
    deinit { sqlite3_close(db) }

    typealias Statement = OpaquePointer
    static func text(_ stmt: Statement, _ n: Int32) -> String {
        sqlite3_column_text(stmt,n).map { String(cString:$0) } ?? ""
    }
    static func bytes(_ stmt: Statement, _ n: Int32) -> Data {
        guard let p = sqlite3_column_blob(stmt,n) else { return Data() }
        return Data(bytes:p,count:Int(sqlite3_column_bytes(stmt,n)))
    }
    func run(_ query: String, _ args: [Any] = [], row: (Statement) throws -> Bool = { _ in true }) throws {
        var handle: OpaquePointer?
        guard sqlite3_prepare_v2(db,query,-1,&handle,nil) == SQLITE_OK, let stmt = handle else { throw VaultError.database }
        defer { sqlite3_finalize(stmt) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i,arg) in args.enumerated() {
            let at = Int32(i+1)
            let rc: Int32
            switch arg {
            case let s as String: rc = sqlite3_bind_text(stmt,at,s,-1,copy)
            case let v as Int64: rc = sqlite3_bind_int64(stmt,at,v)
            case let v as Int: rc = sqlite3_bind_int64(stmt,at,Int64(v))
            case let b as Data: rc = b.withUnsafeBytes { sqlite3_bind_blob(stmt,at,$0.baseAddress,Int32(b.count),copy) }
            default: throw VaultError.invalid
            }
            guard rc == SQLITE_OK else { throw VaultError.database }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: if try !row(stmt) { return }
            case SQLITE_DONE: return
            default: throw VaultError.database
            }
        }
    }
    func value(_ query: String, _ args: [Any] = []) throws -> String? {
        var answer: String?
        try run(query,args) { answer = Self.text($0,0); return false }
        return answer
    }
    func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try work(); try run("COMMIT") }
        catch { try? run("ROLLBACK"); throw error }
    }
}

struct PracticeSection: Identifiable {
    let practice: Practice
    var entries: [Entry] = []
    var count = 0
    var latest = Int64.min
    var hasDraft = false
    var id: PracticeID { practice.id }
}

struct ChangePage {
    var through: Int64 = 0
    var records: [String] = []
    var wire: String { records.isEmpty ? "end" : ([String(through)] + records).joined(separator:"\n") }
}

// A single connection is shared with background searches and network transfers.
// Hold the lock only while accessing SQLite, never during network I/O.
final class Vault: @unchecked Sendable {
    private let sql: SQL
    private let key: SymmetricKey
    private let lock = NSLock()
    private var tags = [PracticeID:String]()
    private(set) var device = ""
    private var generation = ""
    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try work()
    }
    private func seal(_ bytes: Data, id: String) throws -> Data {
        try AES.GCM.seal(bytes,using:key,authenticating:Data(id.utf8)).combined!
    }
    private func unseal(_ bytes: Data, id: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined:bytes),using:key,authenticating:Data(id.utf8))
    }
    private func meta(_ name: String) throws -> String? { try sql.value("SELECT v FROM meta WHERE k=?",[name]) }
    private func set(_ name: String, _ value: String) throws {
        try sql.run("INSERT OR REPLACE INTO meta VALUES(?,?)",[name,value])
    }

    init(legacy file: URL, testingKey: SymmetricKey? = nil) throws {
        let fm = FileManager.default
        let folder = file.deletingLastPathComponent()
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let target = file.deletingPathExtension().appendingPathExtension("sqlite3")
        let bytes: Data?
        do { bytes = try Data(contentsOf:file) }
        catch let err as CocoaError where err.code == .fileReadNoSuchFile { bytes = nil }
        let legacy = try bytes.map { try DiaryData.read($0,allowLegacy:true) }
        sql = try SQL(target)
        #if os(iOS)
        try fm.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:target.path)
        #endif
        try sql.run("PRAGMA secure_delete=ON")
        try sql.run("CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT NOT NULL)")
        try sql.run("CREATE TABLE IF NOT EXISTS items(seq INTEGER PRIMARY KEY AUTOINCREMENT,id TEXT UNIQUE NOT NULL, stamp INTEGER NOT NULL, tag TEXT NOT NULL, done INTEGER NOT NULL, origin TEXT NOT NULL, body BLOB NOT NULL)")
        try sql.run("CREATE INDEX IF NOT EXISTS by_practice ON items(tag,stamp DESC,id)")
        try sql.run("CREATE INDEX IF NOT EXISTS drafts ON items(tag,done,stamp DESC)")
        let fresh = try sql.value("SELECT v FROM meta WHERE k='device'") == nil
        key = try testingKey ?? DeviceKey.load(create:fresh)
        for p in Practice.all {
            tags[p.id] = Data(HMAC<SHA256>.authenticationCode(for:Data(p.id.rawValue.utf8),using:key)).base64EncodedString()
        }
        try sql.transaction {
            if let id = try meta("device") {
                guard let check = try meta("check"), let b = Data(base64Encoded:check),
                      try unseal(b,id:"device") == Data(id.utf8) else { throw VaultError.key }
                device = id
            } else {
                guard try sql.value("SELECT 1 FROM items LIMIT 1") == nil else { throw VaultError.key }
                device = UUID().uuidString
                try set("device",device)
                try set("check",seal(Data(device.utf8),id:"device").base64EncodedString())
            }
            if let legacy {
                for e in legacy.entries { try put(e,origin:"") }
                for id in legacy.deleted { try erase(id.uuidString,origin:"") }
                // Validate every imported row before retiring the plaintext source.
                for e in legacy.entries {
                    let stored = try lookup(e.id.uuidString)
                    if let stored {
                        guard stored == e || stored.newer(than:e) else { throw VaultError.invalid }
                    } else if try !deleted(e.id.uuidString) { throw VaultError.invalid }
                }
                for id in legacy.deleted {
                    guard try deleted(id.uuidString) else { throw VaultError.invalid }
                }
            }
        }
        generation = try sql.value("PRAGMA data_version") ?? ""
        if let bytes {
            guard try Data(contentsOf:file) == bytes else { throw VaultError.conflict }
            try fm.removeItem(at:file)
        }
    }

    private func deleted(_ id: String) throws -> Bool {
        try sql.value("SELECT done FROM items WHERE id=?",[id]) == "2"
    }
    private func decode(_ stmt: SQL.Statement) throws -> Entry {
        let id = SQL.text(stmt,0)
        let e = try JSONDecoder().decode(Entry.self,from:Compression.expand(unseal(SQL.bytes(stmt,1),id:id)))
        guard e.id.uuidString == id, e.valid else { throw VaultError.invalid }
        return e
    }
    private func lookup(_ id: String) throws -> Entry? {
        var e: Entry?
        try sql.run("SELECT id,body FROM items WHERE id=? AND done<>2",[id]) { e = try self.decode($0); return false }
        return e
    }
    private func put(_ e: Entry, origin: String) throws {
        guard e.valid, let tag = tags[e.kind] else { throw VaultError.invalid }
        let id = e.id.uuidString
        if try deleted(id) { return }
        if let prior = try lookup(id), !e.newer(than:prior) { return }
        let body = try seal(Compression.compact(JSONEncoder().encode(e)),id:id)
        try sql.run("INSERT OR REPLACE INTO items(id,stamp,tag,done,origin,body) VALUES(?,?,?,?,?,?)",
                    [id,e.stamp,tag,e.finished ? 1 : 0,origin,body])
    }
    private func erase(_ id: String, origin: String) throws {
        if try deleted(id) { return }
        try sql.run("INSERT OR REPLACE INTO items(id,stamp,tag,done,origin,body) VALUES(?,0,'',2,?,X'')",[id,origin])
    }
    func save(_ entry: Entry, remove: Bool = false) throws {
        try locked {
            try sql.transaction {
                guard try sql.value("PRAGMA data_version") == generation else { throw VaultError.conflict }
                let id = entry.id.uuidString
                if remove || entry.empty {
                    if try lookup(id) != nil { try erase(id,origin:"") }
                    return
                }
                guard try !deleted(id) else { throw VaultError.conflict }
                var e = entry
                let prior = try lookup(id)
                if let prior, prior.answers == e.answers && prior.index == e.index && prior.finished == e.finished { return }
                e.updated = Date(timeIntervalSinceReferenceDate:max(Date().timeIntervalSinceReferenceDate,
                                                                     (prior?.updated.timeIntervalSinceReferenceDate ?? 0) + 0.001))
                e.revision = UUID()
                try put(e,origin:"")
            }
        }
    }
    func draft(_ kind: PracticeID) throws -> Entry? {
        try locked {
            var result: Entry?
            try sql.run("SELECT id,body FROM items WHERE tag=? AND done=0 ORDER BY stamp DESC,id LIMIT 1",[tags[kind]!]) {
                result = try self.decode($0); return false
            }
            return result
        }
    }
    func count() throws -> Int { try locked { Int(try sql.value("SELECT count(*) FROM items WHERE done<>2") ?? "") ?? 0 } }

    func sections(search: String, limits: [PracticeID:Int]) throws -> [PracticeSection] {
        let query = search.trimmingCharacters(in:.whitespacesAndNewlines)
        var groups = [PracticeSection]()
        for p in Practice.all {
            try Task.checkCancellation()
            var group = PracticeSection(practice:p)
            let tag = tags[p.id]!
            let limit = limits[p.id] ?? (query.isEmpty ? 0 : 25)
            if query.isEmpty || p.title.localizedCaseInsensitiveContains(query) {
                try locked {
                    try sql.run("SELECT COUNT(*),MAX(stamp),MIN(done) FROM items WHERE tag=?",[tag]) { stmt in
                        group.count = Int(sqlite3_column_int64(stmt,0))
                        if group.count > 0 {
                            group.latest = sqlite3_column_int64(stmt,1)
                            group.hasDraft = sqlite3_column_int(stmt,2) == 0
                        }
                        return false
                    }
                    if limit > 0 {
                        try sql.run("SELECT id,body FROM items WHERE tag=? ORDER BY stamp DESC,id LIMIT ?",[tag,limit]) {
                            group.entries.append(try self.decode($0)); return true
                        }
                    }
                }
            } else {
                // A private search scans one encrypted row at a time, retaining only this page.
                try locked {
                    try sql.run("SELECT id,body FROM items WHERE tag=? ORDER BY stamp DESC,id",[tag]) {
                        try Task.checkCancellation()
                        let e = try self.decode($0)
                        if e.matches(query) {
                            group.count += 1
                            if group.entries.count < limit { group.entries.append(e) }
                            if group.count == 1 { group.latest = e.stamp }
                        }
                        return true
                    }
                }
            }
            if query.isEmpty || group.count > 0 { groups.append(group) }
        }
        return groups.sorted { $0.latest > $1.latest }
    }

    func cursor(_ peer: String) throws -> Int64 {
        try locked { Int64(try meta("peer:"+peer) ?? "0") ?? 0 }
    }
    func page(after: Int64, peer: String) throws -> ChangePage {
        try locked {
            var page = ChangePage()
            var size = 0
            try sql.run("SELECT id,body,seq,done FROM items WHERE seq>? AND origin<>? ORDER BY seq LIMIT 64",[after,peer]) { stmt in
                let line = try sqlite3_column_int(stmt,3) == 2 ? "-" + SQL.text(stmt,0)
                    : String(decoding:JSONEncoder().encode(self.decode(stmt)),as:UTF8.self)
                if size > 0 && size + line.utf8.count > 262144 { return false }
                page.through = sqlite3_column_int64(stmt,2)
                page.records.append(line)
                size += line.utf8.count + 1
                return true
            }
            return page
        }
    }
    func apply(_ wire: String, from peer: String) throws {
        let parts = wire.split(separator:"\n",maxSplits:65,omittingEmptySubsequences:false).map(String.init)
        guard (2...65).contains(parts.count), let seq = Int64(parts[0]), seq > 0 else { throw VaultError.invalid }
        try locked {
            try sql.transaction {
                guard try sql.value("PRAGMA data_version") == generation else { throw VaultError.conflict }
                let name = "peer:"+peer
                guard let prev = Int64(try meta(name) ?? "0"), prev < seq else { throw VaultError.conflict }
                for line in parts.dropFirst() {
                    if line.hasPrefix("-"), let id = UUID(uuidString:String(line.dropFirst())) {
                        try erase(id.uuidString,origin:peer)
                    } else {
                        try put(JSONDecoder().decode(Entry.self,from:Data(line.utf8)),origin:peer)
                    }
                }
                try set(name,String(seq))
            }
        }
    }
}
