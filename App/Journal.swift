import Foundation
import Combine
import CryptoKit

struct Entry: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: PracticeID
    var revision: UUID?
    var stamp: Int64 { Int64((updated.timeIntervalSinceReferenceDate * 1000).rounded()) }
    var valid: Bool {
        practice.steps.indices.contains(index) && abs(updated.timeIntervalSinceReferenceDate) < 1e11
    }
    func newer(than old: Self) -> Bool {
        stamp != old.stamp ? stamp > old.stamp : (revision?.uuidString ?? "") > (old.revision?.uuidString ?? "")
    }
    var index = 0
    var answers: [String: String] = [:]
    var updated = Date()
    var finished = false

    init(_ practice: Practice) {
        id = UUID()
        kind = practice.id
    }

    var practice: Practice { Practice.all.first { $0.id == kind }! }
    var step: Step { practice.steps[index] }
    var title: String {
        let first = answers[practice.steps[0].id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return first.isEmpty ? practice.title : first
    }
    var empty: Bool { answers.values.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    var canAdvance: Bool {
        step.input == .patterns || !(answers[step.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var last: Bool { index == practice.steps.count - 1 }
    mutating func advance() {
        guard canAdvance, !finished else { return }
        if last { finished = true } else { index += 1 }
    }
    func matches(_ search: String) -> Bool {
        search.isEmpty || practice.title.localizedCaseInsensitiveContains(search)
            || answers.values.contains { $0.localizedCaseInsensitiveContains(search) }
    }
}

struct DiaryData: Codable, Equatable {
    var version = 1
    var entries: [Entry] = []
    var deleted: Set<UUID> = []

    static func read(_ data: Data, allowLegacy: Bool = false) throws -> Self {
        let decoder = JSONDecoder()
        var value: Self
        if allowLegacy, let old = try? decoder.decode([Entry].self, from: data) {
            value = DiaryData(entries: old)
        } else {
            value = try decoder.decode(Self.self, from: data)
        }
        let ids = Set(value.entries.map(\.id))
        guard value.version == 1, ids.count == value.entries.count, ids.isDisjoint(with: value.deleted),
              value.entries.allSatisfy({ $0.valid })
        else { throw CocoaError(.fileReadCorruptFile) }
        value.sort()
        return value
    }

    private mutating func sort() {
        entries.sort { $0.updated == $1.updated ? $0.id.uuidString < $1.id.uuidString : $0.updated > $1.updated }
    }

}

// UI state contains at most one draft per practice. History is queried only on demand.
final class Journal: ObservableObject {
    @Published private(set) var version = 0
    @Published var warning: String?
    private(set) var vault: Vault?
    private var drafts = [PracticeID: Entry]()
    private var pending: Entry?
    private var timer: DispatchWorkItem?

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("daisy/journal.json"), testingKey: SymmetricKey? = nil) {
        do {
            vault = try Vault(legacy:file,testingKey:testingKey)
            try refresh()
        } catch {
            vault = nil
            warning = "Дневник не открыт. Проверь доступ к связке ключей и файлам. Не удаляй приложение или базу данных."
        }
    }

    func refresh() throws {
        guard let vault else { throw VaultError.unavailable }
        for kind in PracticeID.allCases { drafts[kind] = try vault.draft(kind) }
        version += 1
    }
    func draft(for practice: Practice) -> Entry? { drafts[practice.id] }
    func schedule(_ entry: Entry) {
        if let prior = pending, prior.id != entry.id, !flush() { return }
        timer?.cancel()
        guard !entry.empty else { pending = nil; return }
        pending = entry
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        timer = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35,execute:work)
    }
    @discardableResult func flush() -> Bool {
        guard let pending else { return true }
        return save(pending)
    }
    @discardableResult func save(_ entry: Entry, remove: Bool = false) -> Bool {
        if let prior = pending, prior.id != entry.id && !flush() { return false }
        timer?.cancel()
        timer = nil
        do {
            guard let vault else { throw VaultError.unavailable }
            try vault.save(entry,remove:remove)
            pending = nil
            drafts[entry.kind] = try vault.draft(entry.kind)
            version += 1
            return true
        } catch {
            warning = "Не удалось сохранить запись. Проверь свободное место и доступ к дневнику. Если открыто несколько копий daisy, закрой лишние."
            return false
        }
    }
    @discardableResult func remove(_ entry: Entry) -> Bool { save(entry,remove:true) }
}
