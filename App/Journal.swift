import Foundation
import Combine

struct Entry: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: PracticeID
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
              value.entries.allSatisfy({ $0.practice.steps.indices.contains($0.index) && $0.updated.timeIntervalSinceReferenceDate.isFinite })
        else { throw CocoaError(.fileReadCorruptFile) }
        value.sort()
        return value
    }

    private mutating func sort() {
        entries.sort { $0.updated == $1.updated ? $0.id.uuidString < $1.id.uuidString : $0.updated > $1.updated }
    }

    func merged(with peer: Self) -> Self {
        let removed = deleted.union(peer.deleted)
        var latest: [UUID: Entry] = [:]
        for item in entries + peer.entries where !removed.contains(item.id) {
            if let current = latest[item.id], current.updated >= item.updated { continue }
            latest[item.id] = item
        }
        var result = Self(entries: Array(latest.values), deleted: removed)
        result.sort()
        return result
    }
}

final class Journal: ObservableObject {
    @Published private(set) var snapshot = DiaryData()
    var entries: [Entry] { snapshot.entries }
    @Published var warning: String?
    private let file: URL
    private var blocked = false
    private var lastFile: Data?

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("daisy/journal.json")) {
        self.file = file
        do {
            let data = try Data(contentsOf: file)
            snapshot = try DiaryData.read(data, allowLegacy: true)
            lastFile = data
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // The first launch has no journal yet.
        } catch {
            blocked = true
            warning = "Не удалось открыть дневник. Запись отключена, чтобы сохранить исходный файл. Проверь доступ к нему и перезапусти приложение."
        }
    }

    func draft(for practice: Practice) -> Entry? {
        entries.first { !$0.finished && $0.kind == practice.id }
    }

    @discardableResult
    func save(_ entry: Entry) -> Bool {
        var current = entry
        current.updated = Date()
        var items = entries.filter { $0.id != current.id }
        if !current.empty { items.insert(current, at: 0) }
        var removed = snapshot.deleted
        if current.empty && entries.contains(where: { $0.id == current.id }) { removed.insert(current.id) }
        if !current.empty { removed.remove(current.id) }
        return write(DiaryData(entries: items, deleted: removed))
    }

    @discardableResult
    func remove(_ entry: Entry) -> Bool {
        write(DiaryData(entries: entries.filter { $0.id != entry.id }, deleted: snapshot.deleted.union([entry.id])))
    }

    func accept(_ peer: DiaryData) throws -> DiaryData {
        let result = snapshot.merged(with: peer)
        guard write(result) else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    private func write(_ items: DiaryData) -> Bool {
        guard !blocked else {
            warning = "Дневник недоступен. Изменения не сохранены."
            return false
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // Refuse to overwrite a file another instance changed while this one was running.
            var existing: Data?
            do { existing = try Data(contentsOf: file) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { existing = nil }
            guard lastFile == existing else {
                blocked = true
                warning = "Дневник изменился в другом окне. Чтобы не потерять записи, закрой другие копии daisy и открой приложение заново."
                return false
            }
            let data = try JSONEncoder().encode(items)
            #if os(iOS)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: file, options: .atomic)
            #endif
            lastFile = data
            snapshot = items
            return true
        } catch {
            warning = "Не удалось сохранить изменения. Проверь свободное место и доступ к дневнику."
            return false
        }
    }
}

struct PracticeSection: Identifiable {
    let practice: Practice
    let entries: [Entry]
    var id: PracticeID { practice.id }

    static func sections(_ items: [Entry], search: String) -> [PracticeSection] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let grouped = Dictionary(grouping: items.filter { $0.matches(term) }, by: \.kind)
        return Practice.all.compactMap { practice in
            let rows = grouped[practice.id] ?? []
            guard term.isEmpty || !rows.isEmpty else { return nil }
            return PracticeSection(practice: practice, entries: rows)
        }.sorted { ($0.entries.first?.updated ?? .distantPast) > ($1.entries.first?.updated ?? .distantPast) }
    }
}
