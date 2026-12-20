import CryptoKit
import Foundation

@main
struct JournalTests {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("journal.json")
        let key = SymmetricKey(size:.bits256)
        let journal = Journal(file:file,testingKey:key)
        precondition((try? journal.vault?.count()) == 0 && journal.warning == nil)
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
                let reopened = Journal(file:file,testingKey:key).draft(for: practice)
                precondition(reopened?.index == entry.index && reopened?.answers == entry.answers)
                entry.advance()
                precondition(journal.save(entry))
            }
            precondition(entry.finished && entry.matches("тЕсТ"))
            precondition(journal.draft(for: practice) == nil)
        }
        let vault = journal.vault!
        let all = try vault.sections(search:"",limits:Dictionary(uniqueKeysWithValues:PracticeID.allCases.map { ($0,25) })).flatMap(\.entries)
        precondition(all.count == 9)
        let second = Journal(file:file,testingKey:key)
        var draft = Entry(Practice.all[0])
        draft.answers["event"] = "Новая встреча"
        journal.schedule(draft)
        precondition(journal.flush())
        draft.answers["event"] = ""
        journal.schedule(draft)
        precondition(journal.flush())
        draft.answers["event"] = "Другая встреча"
        precondition(journal.save(draft))
        precondition(!second.save(draft))
        let groups = try vault.sections(search:"",limits:[:])
        precondition(groups.count == 9 && groups.first(where:{ $0.id == draft.kind })?.count == 2 && groups.allSatisfy { $0.entries.isEmpty })
        let found = try vault.sections(search:" ВСТРЕЧА  ",limits:[:])
        precondition(found.first?.entries.first?.answers == draft.answers)
        let titles = try vault.sections(search:"три колонки",limits:[:])
        precondition(titles.map(\.id) == [.columns])
        let target = dir.appendingPathComponent("journal.sqlite3")
        let bytes = try Data(contentsOf:target)
        precondition(bytes.range(of:Data("Другая встреча".utf8)) == nil && bytes.range(of:Data("event".utf8)) == nil)
        precondition(Journal(file:file,testingKey:SymmetricKey(size:.bits256)).vault == nil)
        let unchanged = try Data(contentsOf:target)
        precondition(bytes == unchanged)
        for record in all+[draft] { precondition(journal.remove(record)) }
        precondition((try? vault.count()) == 0 && !journal.save(draft))
        let damaged = Data("invalid".utf8)
        try damaged.write(to:file)
        let blocked = Journal(file:file,testingKey:key)
        precondition(blocked.warning != nil && !blocked.save(draft))
        let intact = try Data(contentsOf:file)
        precondition(intact == damaged)

        let other = dir.appendingPathComponent("other.json")
        try JSONEncoder().encode([draft]).write(to:other)
        let a = try Vault(legacy:other,testingKey:key)
        precondition((try? a.count()) == 1 && !FileManager.default.fileExists(atPath:other.path))
        let migration = dir.appendingPathComponent("migration.json")
        let rows = (1...1200).map { i -> Entry in
            var e = Entry(Practice.all[0])
            e.answers["event"] = "Образец \(i)"
            e.finished = true
            return e
        }
        try JSONEncoder().encode(DiaryData(entries:rows,deleted:[draft.id])).write(to:migration)
        let b = try Vault(legacy:migration,testingKey:key)
        precondition((try? b.count()) == 1200 && !FileManager.default.fileExists(atPath:migration.path))
        let loaded = try b.sections(search:"",limits:[rows[0].kind:25])
        precondition(loaded.first?.entries.count == 25 && loaded.first?.count == 1200)
        let matches = try b.sections(search:"образец",limits:[rows[0].kind:50])
        precondition(matches.first?.entries.count == 50 && matches.first?.count == 1200)
        let peer = b.device
        let first = try b.page(after:0,peer:a.device)
        precondition(first.records.count == 64)
        do { try a.apply(first.wire+"\ninvalid",from:peer); preconditionFailure() } catch {}
        do { try a.apply("1\n"+first.records[0]+"\ninvalid",from:peer); preconditionFailure() } catch {}
        precondition((try? a.cursor(peer)) == 0 && (try? a.count()) == 1)
        try a.apply(first.wire,from:peer)
        precondition((try? a.cursor(peer)) == first.through && (try? a.count()) == 65)
        do { try a.apply(first.wire,from:peer); preconditionFailure() } catch {}
        let size = try Data(contentsOf:dir.appendingPathComponent("migration.sqlite3")).count
        print("OK · 9 practices · migration, drafts, conflicts, deletion, search, wrong key, rollback, paging · 1200 rows in \(size) bytes")
    }
}
