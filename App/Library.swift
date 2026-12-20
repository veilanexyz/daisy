import SwiftUI

struct JournalList: View {
    @EnvironmentObject var journal: Journal
    @Binding var search: String
    var select: (Entry) -> Void
    var begin: (Practice) -> Void
    @State private var limits = [PracticeID:Int]()
    @State private var groups = [PracticeSection]()
    @State private var loading = true
    struct Request: Equatable {
        let version: Int
        let search: String
        let limits: [PracticeID:Int]
    }
    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.secondaryInk)
                TextField("Поиск по всем практикам", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(Press()).accessibilityLabel("Очистить поиск")
                }
            }.font(.system(size: 16)).padding(13).background(Color.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            if loading { ProgressView() } else if groups.isEmpty {
                Text("Совпадений нет").font(.headline).padding(.top, 30)
                Button("Сбросить поиск") { search = "" }.buttonStyle(Press()).foregroundStyle(Color.berry)
            }
            VStack(spacing: 0) {
                ForEach(groups) { group in
                    let searching = !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    JournalGroup(group:group, open:searching || limits[group.id] != nil,
                                 searching:searching, toggle:{
                        limits[group.id] = limits[group.id] == nil ? 25 : nil
                    }, more:{ limits[group.id] = group.entries.count + 25 }, select:select, begin:begin)
                }
            }
        }
        .onChange(of:search) { _,_ in limits.removeAll() }
        .task(id: Request(version:journal.version,search:search,limits:limits)) {
            guard let vault = journal.vault else { loading = false; return }
            loading = true
            let q = search, pages = limits
            do {
                if !q.isEmpty { try await Task.sleep(for:.milliseconds(220)) }
                let task = Task.detached { try vault.sections(search:q,limits:pages) }
                let result = try await withTaskCancellationHandler(operation:{ try await task.value },onCancel:{ task.cancel() })
                try Task.checkCancellation()
                groups = result
                loading = false
            } catch is CancellationError {} catch {
                loading = false
                journal.warning = "Не удалось прочитать раздел дневника."
            }
        }
    }
}

struct JournalGroup: View {
    let group: PracticeSection
    let open: Bool
    var searching = false
    var toggle: () -> Void
    var more: () -> Void
    var select: (Entry) -> Void
    var begin: (Practice) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.practice.title)
                            .font(.system(size: 17, weight: .medium))
                        if !open && group.hasDraft {
                            Text("Есть черновик").font(.subheadline).foregroundStyle(Color.berry)
                        }
                    }
                    Spacer(minLength: 3)
                    Text("\(group.count)").monospacedDigit().foregroundStyle(Color.secondaryInk)
                    if !searching {
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.berry)
                    }
                }.frame(minHeight: 60).contentShape(Rectangle())
            }.buttonStyle(Press()).disabled(searching)
                .accessibilityValue(open ? "Раскрыто" : "Свёрнуто")
            if open {
                ForEach(group.entries) { item in
                    Button { select(item) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    Text(item.updated.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier: "ru_RU"))))
                                    if !item.finished { Text("Черновик").foregroundStyle(Color.berry) }
                                }.font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryInk)
                                Text(item.title).font(.system(size: 16)).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.secondaryInk)
                        }.padding(.vertical, 11)
                    }.buttonStyle(Press())
                }
                if group.count > group.entries.count {
                    Button("Показать ещё",action:more).buttonStyle(Press())
                        .foregroundStyle(Color.berry).frame(minHeight:44)
                }
                if !searching {
                    Button { begin(group.practice) } label: {
                        Label(group.hasDraft ? "Продолжить черновик" : "Новая запись",
                              systemImage: group.hasDraft ? "pencil" : "plus")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(Color.berry).frame(minHeight: 44)
                    }.buttonStyle(Press()).padding(.bottom, 5)
                }
            }
            Divider()
        }
    }
}

struct Guide: View {
    let practice: Practice
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Как выполнять").font(.headline).foregroundStyle(Color.berry)
            Text(practice.guide).lineSpacing(3)
            Text("«Терапия настроения» · гл. \(practice.chapter)").font(.caption).foregroundStyle(Color.secondaryInk)
        }.padding().frame(maxWidth: .infinity, alignment: .leading).background(Color.blush, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct Help: View {
    let select: (Practice) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Как пользоваться daisy").font(.title2.bold())
            Text("Выбери практику и отвечай по одному шагу. Значок вопроса открывает подсказку. Время указано примерно, без учёта перерывов. Можно остановиться в любой момент.")
            Text("В дневнике у каждой практики есть свой раздел. Первый ответ создаёт черновик. Открой ту же практику или найди запись в дневнике, чтобы продолжить. После завершения можно начать заново.")
            Text("Инструкции").font(.title2.bold()).padding(.top, 9)
            ForEach(Practice.all) { practice in
                DisclosureGroup {
                    Guide(practice: practice).padding(.vertical, 10)
                    ForEach(practice.steps, id: \.id) { step in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(step.title).bold()
                            Text(step.hint)
                            if !step.example.isEmpty { Text(step.example).italic().foregroundStyle(Color.secondaryInk) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 7)
                    }
                    Button { select(practice) } label: { Text("К практике").pill() }.buttonStyle(Press()).padding(.vertical, 10)
                } label: { Text(practice.title).font(.headline) }.padding(.vertical, 8)
                Divider()
            }
            DisclosureGroup {
                ForEach(Pattern.all) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).bold()
                        Text(item.meaning)
                        Text(item.example).italic().foregroundStyle(Color.secondaryInk)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }
            } label: { Text("Ловушки мышления").font(.headline) }.padding(.vertical, 8)
            Divider()
            Text("Личные записи").font(.title2.bold()).padding(.top, 9)
            Text("Тексты записей хранятся в зашифрованном виде в SQLite. Удаление приложения или потеря ключа может лишить доступа к ним. Синхронизация выключена по умолчанию. Во время обмена между устройствами передаётся зашифрованная порция изменений по локальной сети. Чтобы удалить запись на других устройствах, синхронизируй их после удаления. В приложении нет отдельного пароля. Файл может попасть в системную резервную копию. Чтобы удалить запись, открой её и нажми на корзину.")
            Text("О приложении").font(.title2.bold())
            Text("Независимый дневник для самонаблюдения по мотивам книги Дэвида Бернса «Терапия настроения». Упражнения адаптированы, примеры вымышлены. Приложение не ставит диагнозов и не заменяет помощь специалиста.")
        }.font(.body).lineSpacing(3)
    }
}
