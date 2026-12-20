import Foundation

@main
struct JournalTests {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("journal.json")
        let journal = Journal(file: file)
        precondition(journal.entries.isEmpty && journal.warning == nil)
        precondition(Set(Practice.all.map(\.id)) == Set(PracticeID.allCases))
        for practice in Practice.all {
            precondition(Set(practice.steps.map(\.id)).count == practice.steps.count)
            var entry = Entry(practice)
            precondition(entry.empty && !entry.canAdvance)
            entry.advance()
            precondition(entry.index == 0)
            for step in practice.steps {
                precondition(entry.step.id == step.id)
                switch step.input {
                case .text:
                    entry.answers[step.id] = "   \n"
                    precondition(!entry.canAdvance)
                    entry.answers[step.id] = "Тест — " + step.example
                case .patterns: precondition(entry.canAdvance)
                case .score: entry.answers[step.id] = step.id == "before" ? "100" : "0"
                }
                precondition(entry.canAdvance)
                precondition(journal.save(entry))
                let reopened = Journal(file: file).draft(for: practice)
                precondition(reopened?.index == entry.index && reopened?.answers == entry.answers)
                entry.advance()
                precondition(journal.save(entry))
            }
            precondition(entry.finished && entry.matches("тЕсТ"))
            precondition(journal.draft(for: practice) == nil)
        }
        let all = Journal(file: file)
        precondition(all.entries.count == Practice.all.count)
        let original = try Data(contentsOf: file)
        var draft = Entry(Practice.all[0])
        draft.answers["event"] = "Новая встреча"
        let sample = [draft] + all.entries
        let groups = PracticeSection.sections(sample, search: "")
        precondition(groups.count == 9 && groups[0].entries.count == 2)
        precondition(groups[0].entries.first == draft)
        precondition(groups.allSatisfy { group in group.entries.allSatisfy { $0.kind == group.id } })
        precondition(PracticeSection.sections([], search: "").count == 9)
        precondition(PracticeSection.sections(sample, search: "   ВСТРЕЧА  ").first?.entries == [draft])
        precondition(PracticeSection.sections(sample, search: "три колонки").map(\.id) == [.columns])
        precondition(PracticeSection.sections(sample, search: "zxyw123").isEmpty)
        let unchanged = try Data(contentsOf: file)
        precondition(original == unchanged)
        for record in all.entries { precondition(all.remove(record)) }
        precondition(Journal(file: file).entries.isEmpty)
        precondition(!journal.save(draft))
        precondition(Journal(file:file).entries.isEmpty)
        let damaged = Data("invalid".utf8)
        try damaged.write(to: file)
        let blocked = Journal(file: file)
        precondition(blocked.warning != nil && !blocked.save(Entry(Practice.all[0])))
        let intact = try Data(contentsOf: file)
        precondition(intact == damaged)
        print("OK · \(Practice.all.count) practices · save, resume, finish, search, delete, corrupt file")
    }
}
