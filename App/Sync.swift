import Foundation
import CryptoKit
import Darwin
import SwiftUI

enum LocalLink {
    enum Failure: Error { case invalid, io, size, timeout }
    static let limit = Compression.limit
    static let packetLimit = limit + 65536

    static func isLAN(_ address: String) -> Bool {
        let fields = address.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 4, fields.allSatisfy({ UInt8($0).map(String.init) == String($0) }) else { return false }
        let b = Int(fields[1])!
        return fields[0] == "10" || (fields[0] == "192" && b == 168) || (fields[0] == "172" && (16...31).contains(b))
    }

    static func addresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result = [String]()
        var cursor = list
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard let ip = item.ifa_addr, ip.pointee.sa_family == AF_INET,
                  String(cString: item.ifa_name).hasPrefix("en") else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ip, socklen_t(ip.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(cString: buf)
                if isLAN(value) { result.append(value) }
            }
        }
        return result
    }

    static func openSocket() throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.io }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        return fd
    }

    static func ready(_ fd: Int32, _ events: Int16, _ until: TimeInterval) throws {
        var p = pollfd(fd:fd, events:events, revents:0)
        while Date.timeIntervalSinceReferenceDate < until {
            try Task.checkCancellation()
            let n = poll(&p, 1, 150)
            if n > 0 { return }
            if n < 0 && errno != EINTR { throw Failure.io }
        }
        throw Failure.timeout
    }

    static func endpoint<T>(_ ip: String, _ port: UInt16, _ run: (UnsafePointer<sockaddr>,socklen_t)->T) -> T {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr(ip)
        return withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { run($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    static func sendPacket(_ fd: Int32, _ bytes: Data) throws {
        guard bytes.count <= packetLimit else { throw Failure.size }
        var len = UInt32(bytes.count).bigEndian
        let packet = Data(bytes:&len, count:4) + bytes
        let end = Date.timeIntervalSinceReferenceDate + 15
        try packet.withUnsafeBytes { p in
            var offset = 0
            while offset < packet.count {
                try ready(fd, Int16(POLLOUT), end)
                let n = send(fd,p.baseAddress! + offset,packet.count - offset,MSG_DONTWAIT)
                if n < 0 && errno == EAGAIN { continue }
                guard n > 0 else { throw Failure.io }
                offset += n
            }
        }
    }

    static func receive(_ fd: Int32) throws -> Data {
        let end = Date.timeIntervalSinceReferenceDate + 15
        func read(_ size: Int) throws -> Data {
            var bytes = Data(count:size)
            try bytes.withUnsafeMutableBytes { p in
                var offset = 0
                while offset < size {
                    try ready(fd, Int16(POLLIN), end)
                    let n = recv(fd,p.baseAddress! + offset,size - offset,MSG_DONTWAIT)
                    if n < 0 && errno == EAGAIN { continue }
                    guard n > 0 else { throw Failure.io }
                    offset += n
                }
            }
            return bytes
        }
        let count = try read(4).reduce(0) { ($0 << 8) | Int($1) }
        guard (28...packetLimit).contains(count) else { throw Failure.size }
        return try read(count)
    }

    // Bind both streams to the first guest nonce, direction and message number.
    private final class Channel {
        let fd: Int32, key: SymmetricKey, host: Bool
        var token = Data()
        var sent = 0, received = 0
        init(_ fd: Int32, _ key: SymmetricKey, host: Bool) {
            self.fd = fd; self.key = key; self.host = host
        }
        func aad(_ out: Bool, _ index: Int) -> Data {
            Data("daisy2/\(out ? "out" : "in")/\(index)".utf8) + token
        }
        func write(_ value: String) throws {
            let frame = try AES.GCM.seal(Compression.pack(Data(value.utf8)),using:key,authenticating:aad(host,sent)).combined!
            try sendPacket(fd,frame)
            if token.isEmpty { token = frame.prefix(12) }
            sent += 1
        }
        func read() throws -> String {
            let frame = try receive(fd)
            let data = try AES.GCM.open(AES.GCM.SealedBox(combined:frame),using:key,authenticating:aad(!host,received))
            if token.isEmpty { token = frame.prefix(12) }
            received += 1
            guard let value = String(data:try Compression.unpack(data),encoding:.utf8) else { throw Failure.invalid }
            return value
        }
        func exchange(_ vault: Vault) throws {
            let remote: String, cursor: String
            if host {
                remote = try read()
                guard UUID(uuidString:remote)?.uuidString == remote, remote != vault.device else { throw Failure.invalid }
                try write(vault.device + ":" + String(vault.cursor(remote)))
                cursor = try read()
            } else {
                try write(vault.device)
                let parts = try read().components(separatedBy:":")
                guard parts.count == 2, UUID(uuidString:parts[0])?.uuidString == parts[0], parts[0] != vault.device else { throw Failure.invalid }
                remote = parts[0]
                cursor = parts[1]
                try write(String(vault.cursor(remote)))
            }
            guard var after = Int64(cursor), after >= 0 else { throw Failure.invalid }
            func push() throws {
                while true {
                    let page = try vault.page(after:after,peer:remote)
                    try write(page.wire)
                    if page.records.isEmpty { return }
                    after = page.through
                }
            }
            func pull() throws {
                while true {
                    let message = try read()
                    try Task.checkCancellation()
                    if message == "end" { return }
                    try vault.apply(message,from:remote)
                }
            }
            if host {
                try pull()
                try push()
                guard try read() == "ok" else { throw Failure.invalid }
            } else {
                try push()
                try pull()
                try write("ok")
            }
        }
    }

    static func serve(ip: String, vault: Vault, announce: @MainActor (String) -> Void) async throws {
        let fd = try openSocket()
        defer { close(fd) }
        guard endpoint(ip,0,{ bind(fd,$0,$1) }) == 0, listen(fd,1) == 0 else { throw Failure.io }
        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let rc = withUnsafeMutablePointer(to:&addr) { p in
            p.withMemoryRebound(to:sockaddr.self,capacity:1) { getsockname(fd,$0,&len) }
        }
        guard rc == 0 else { throw Failure.io }
        let key = SymmetricKey(size:.bits128)
        let raw = key.withUnsafeBytes { Data($0) }.base64EncodedString()
            .replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").prefix(22)
        await announce("\(ip):\(UInt16(bigEndian:addr.sin_port))/\(raw)")
        try ready(fd,Int16(POLLIN),Date.timeIntervalSinceReferenceDate + 180)
        let peer = accept(fd,nil,nil)
        guard peer >= 0 else { throw Failure.io }
        defer { close(peer) }
        var yes:Int32 = 1
        setsockopt(peer,SOL_SOCKET,SO_NOSIGPIPE,&yes,4)
        try Channel(peer,key,host:true).exchange(vault)
    }

    static func join(_ code: String, vault: Vault, loopbackTest: Bool = false) async throws {
        let parts = code.components(separatedBy:CharacterSet(charactersIn:":/"))
        guard parts.count == 3, isLAN(parts[0]) || (loopbackTest && parts[0] == "127.0.0.1"),
              let port = UInt16(parts[1]), port >= 1024, parts[2].count == 22,
              let raw = Data(base64Encoded:parts[2].replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")+"=="),
              raw.count == 16 else { throw Failure.invalid }
        let key = SymmetricKey(data:raw)
        let fd = try openSocket()
        defer { close(fd) }
        _ = fcntl(fd,F_SETFL,O_NONBLOCK)
        let rc = endpoint(parts[0],port) { connect(fd,$0,$1) }
        guard rc == 0 || errno == EINPROGRESS else { throw Failure.io }
        try ready(fd,Int16(POLLOUT),Date.timeIntervalSinceReferenceDate + 10)
        var err:Int32 = 0
        var size:socklen_t = 4
        guard getsockopt(fd,SOL_SOCKET,SO_ERROR,&err,&size) == 0 && err == 0 else { throw Failure.io }
        try Channel(fd,key,host:false).exchange(vault)

    }
}

struct SyncPanel: View {
    @EnvironmentObject var journal: Journal
    @State private var supplied = ""
    @State private var code = ""
    @State private var status = ""
    @State private var job: Task<Void,Never>?
    @State private var ip = LocalLink.addresses().first ?? ""
    @Environment(\.scenePhase) var phase
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Text("Оба устройства должны быть в одной доверенной сети Wi-Fi. Обмен разовый, без облака. На обоих устройствах нужна daisy 0.3 или новее.")
            Text("Код даёт доступ ко всему дневнику. Используй его только на своих устройствах. Записи объединятся, удаления перенесутся. При изменении одной записи останется более свежая версия.")
                .foregroundStyle(Color.secondaryInk)
            #if os(macOS)
            Divider()
            Text("На этом Mac").font(.title3.bold())
            if job == nil {
                if LocalLink.addresses().count > 1 {
                    Picker("Адрес",selection:$ip) {
                        ForEach(LocalLink.addresses(), id:\.self) { Text($0) }
                    }
                }
                Button { start(host:true) } label: { Text("Создать код на 3 минуты").pill() }
            }
            if !code.isEmpty {
                Text(code).font(.system(.body,design:.monospaced)).textSelection(.enabled).padding().panel()
            }
            #endif
            if job == nil {
                Divider()
                Text("Подключиться к компьютеру").font(.title3.bold())
                Text("Введи весь код с экрана Mac или ПК, включая адрес и порт.")
                SecureField("Одноразовый код",text:$supplied).textFieldStyle(.plain)
                    .padding(14).panel(12)
                    #if os(iOS)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    #endif
                Button { start(host:false) } label: { Text("Объединить дневники").pill() }
                    .disabled(supplied.isEmpty).opacity(supplied.isEmpty ? 0.5 : 1)
            } else {
                Button("Остановить") { job?.cancel() }
            }
            if !status.isEmpty { Text(status).foregroundStyle(Color.berry) }
        }.font(.system(size:16)).lineSpacing(3).buttonStyle(Press())
            .onDisappear { job?.cancel() }
            .onChange(of:phase) { _, value in if value == .background { job?.cancel() } }
    }
    @MainActor func start(host: Bool) {
        guard job == nil, journal.flush(), let vault = journal.vault else { return }
        let input = supplied.trimmingCharacters(in:.whitespacesAndNewlines)
        supplied = ""
        status = host ? "Ожидаю второе устройство…" : "Соединение…"
        job = Task {
            defer { code = ""; job = nil; try? journal.refresh() }
            do {
                if host {
                    let available = LocalLink.addresses()
                    guard let chosen = available.contains(ip) ? ip : available.first else { throw LocalLink.Failure.io }
                    try await LocalLink.serve(ip:chosen,vault:vault) { code = $0 }
                } else {
                    try await LocalLink.join(input,vault:vault)
                }
                status = "Обмен завершён. Проверь результат на втором устройстве."
            } catch {
                if Task.isCancelled { status = "Обмен остановлен. Уже принятые изменения сохранены." }
                else if error is Compression.Error { status = "Не удалось передать данные. Лимит одной порции — 8 МиБ." }
                else { status = "Нет соединения или код не подошёл. Проверь локальную сеть, доступ к ней и создай новый код." }
            }
        }
    }
}
