import SwiftUI

struct Session: View {
    @EnvironmentObject var journal: Journal
    @Environment(\.scenePhase) var phase
    @Environment(\.dismiss) var dismiss
    @State var entry: Entry
    @State private var showGuide = false
    @State private var confirmDelete = false
    @FocusState private var typing: Bool
    var practice: Practice { entry.practice }
    var step: Step { entry.step }
    var answer: String { entry.answers[step.id] ?? "" }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(practice.title).font(.headline)
                Spacer()
                Button {
                    typing = false
                    showGuide.toggle()
                } label: {
                    Image(systemName: showGuide ? "questionmark.circle.fill" : "questionmark.circle")
                        .font(.title2).frame(width: 38, height: 44)
                }.accessibilityLabel("Как выполнять")
                Button { close() } label: {
                    Image(systemName: "xmark").font(.headline).frame(width: 38, height: 44)
                }.accessibilityLabel("Закрыть")
            }.buttonStyle(Press()).padding(.horizontal, 22).padding(.vertical, 9)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    if showGuide { Guide(practice: practice) }
                    if entry.finished { summary } else { editor }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }.id("\(entry.index)-\(entry.finished)-\(showGuide)")
                .scrollDismissesKeyboard(.interactively)
            Divider()
            footer.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .background(Color.paper).foregroundStyle(Color.ink).tint(.berry)
        .onChange(of:phase) { _,newPhase in if newPhase != .active { journal.flush() } }
        .onDisappear { journal.flush() }
        .interactiveDismissDisabled(!entry.finished && !entry.empty)
        .confirmationDialog("Удалить запись без возможности восстановления?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if journal.remove(entry) { dismiss() } }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Дневник", isPresented: Binding(get: { journal.warning != nil }, set: { if !$0 { journal.warning = nil } })) {
            Button("Закрыть") { journal.warning = nil }
        } message: { Text(journal.warning ?? "") }
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") { typing = false }
            }
        }
        #endif
    }

    var editor: some View {
        Group {
            HStack {
                Text("Шаг \(entry.index + 1) из \(practice.steps.count)").foregroundStyle(Color.berry)
                Spacer()
                if !entry.empty { Text("Черновик").foregroundStyle(Color.secondaryInk) }
            }.font(.subheadline)
            ProgressView(value: Double(entry.index+1), total: Double(practice.steps.count))
            if practice.pauseAt == step.id {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Время попробовать").font(.headline)
                    Text("Можно закрыть запись и вернуться к ней через «Дневник», когда закончишь дело.")
                    Button("Продолжить позже") { close() }.foregroundStyle(Color.berry).buttonStyle(Press())
                }.padding().panel()
            }
            if entry.index > 0 {
                DisclosureGroup("Предыдущие ответы") {
                    answers(Array(practice.steps.prefix(entry.index)))
                }.font(.subheadline)
            }
            Text(step.title).font(.system(.title2, design: .default, weight: .semibold))
            Text(step.hint).font(.body).lineSpacing(3)
            switch step.input {
            case .text:
                TextField("Твой ответ", text: Binding(get: { answer }, set: update), axis: .vertical)
                    .focused($typing).lineLimit(4...9).textFieldStyle(.plain)
                    .font(.system(size: 17)).padding(16).panel(15)
                    .overlay(RoundedRectangle(cornerRadius: 15).stroke(typing ? Color.berry : .clear))
                VStack(alignment: .leading, spacing: 6) {
                    Text("Пример").font(.subheadline.bold()).foregroundStyle(Color.berry)
                    Text(step.example).italic().foregroundStyle(Color.secondaryInk)
                }.textSelection(.enabled)
            case .score:
                score
            case .patterns:
                ForEach(Pattern.all) { item in
                    let choices = answer.components(separatedBy: "\n").filter { !$0.isEmpty }
                    let selected = choices.contains(item.name)
                    Button {
                        update((selected ? choices.filter { $0 != item.name } : choices + [item.name]).joined(separator: "\n"))
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(Color.berry)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.name).bold()
                                Text(item.meaning).font(.subheadline)
                                Text(item.example).italic().font(.subheadline).foregroundStyle(Color.secondaryInk)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.padding().panel(15)
                    }.buttonStyle(Press()).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    var score: some View {
        VStack(spacing: 14) {
            Text(answer.isEmpty ? "—" : answer).font(.system(size: 46, weight: .semibold, design: .default)).foregroundStyle(Color.berry)
            Slider(value: Binding(get: { Double(answer) ?? 50 }, set: { update(String(Int($0))) }), in: 0...100, step: 1)
                .accessibilityLabel(step.title)
            HStack {
                ForEach([0,25,50,75,100], id: \.self) { value in
                    Button { update(String(value)) } label: {
                        Text(String(value)).frame(maxWidth: .infinity, minHeight: 40)
                            .background(answer == String(value) ? Color.blush : Color.paper, in: Capsule())
                    }.buttonStyle(Press())
                }
            }
        }.padding().panel()
    }
    var summary: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Запись сохранена", systemImage: "checkmark.circle.fill").font(.title3.bold()).foregroundStyle(Color.berry)
            if let label = practice.comparison {
                comparison(label, "before", "after")
                if entry.kind == .start { comparison("Удовольствие", "joyBefore", "joyAfter") }
            }
            answers(practice.steps)
        }
    }
    func comparison(_ title: String, _ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).bold()
            Text(entry.kind == .diary ? "До и после" : "Прогноз и результат").font(.subheadline)
            Text("\(entry.answers[a] ?? "—")  →  \(entry.answers[b] ?? "—")").font(.title2.bold()).foregroundStyle(Color.berry)
        }.frame(maxWidth: .infinity, alignment: .leading).padding().panel()
    }
    func answers(_ steps: [Step]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(steps, id: \.id) { point in
                VStack(alignment: .leading, spacing: 6) {
                    Text(point.title).font(.subheadline.bold()).foregroundStyle(Color.berry)
                    let value = entry.answers[point.id] ?? ""
                    Text(value.isEmpty ? "Пропущено" : value).font(.body).textSelection(.enabled)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding().panel()
    }
    var footer: some View {
        HStack(spacing: 12) {
            if !entry.empty {
                Button { confirmDelete = true } label: {
                    Image(systemName: "trash").frame(width: 36, height: 44)
                }.accessibilityLabel("Удалить запись")
            }
            if !entry.finished && entry.index > 0 {
                Button("Назад") {
                    typing = false
                    showGuide = false
                    entry.index -= 1
                    journal.save(entry)
                }.frame(minHeight: 44)
            }
            Spacer()
            Button {
                if entry.finished { dismiss(); return }
                typing = false
                showGuide = false
                var next = entry
                next.advance()
                if journal.save(next) { entry = next }
            } label: {
                Text(entry.finished ? "Готово" : entry.last ? "Завершить" : step.input == .patterns && answer.isEmpty ? "Пропустить" : "Далее")
                    .pill().opacity(entry.canAdvance || entry.finished ? 1 : 0.45)
            }.disabled(!entry.finished && !entry.canAdvance)
        }.buttonStyle(Press()).foregroundStyle(Color.berry)
    }
    func update(_ text: String) {
        entry.answers[step.id] = text
        journal.schedule(entry)
    }
    func close() {
        if entry.finished || journal.save(entry) { dismiss() }
    }
}
