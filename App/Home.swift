import SwiftUI

enum SectionID: String, CaseIterable {
    case practice = "Практики", journal = "Дневник", help = "Справка", sync = "Синхронизация"
    var icon: String {
        switch self {
        case .practice: return "square.grid.2x2"
        case .journal: return "book.closed"
        case .help: return "questionmark.circle"
        case .sync: return "arrow.triangle.2.circlepath"
        }
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .contentShape(Rectangle())
    }
}

extension View {
    func panel(_ radius: CGFloat = 20) -> some View {
        background(.white, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Color.edge, lineWidth: 1))
    }
    func pill() -> some View {
        font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 22).frame(minHeight: 44).background(Color.berry, in: Capsule())
    }
}

struct Logo: View {
    var small = false
    var body: some View {
        HStack(spacing: 8) {
            Blossom().frame(width: small ? 21 : 28)
            Text("daisy").font(.system(size: small ? 21 : 26, weight: .semibold, design: .serif)).tracking(-1)
        }.foregroundStyle(Color.berry)
    }
}

struct AppView: View {
    @EnvironmentObject var journal: Journal
    @State private var section = SectionID.practice
    @State private var category: Category?
    @State private var openEntry: Entry?
    @State private var search = ""
    var compact: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !compact { sidebar }
                VStack(spacing: 0) {
                    if compact { Logo(small: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 19).padding(.vertical, 12) }
                    PageScroll {
                        VStack(alignment: .leading, spacing: compact ? 19 : 25) {
                            HStack(alignment: .center) {
                                Text(section.rawValue)
                                .font(.system(size: compact ? 29 : 34, weight: .bold, design: .default))
                                Spacer(minLength: 4)
                                if section == .practice || section == .journal {
                                    Cat().frame(width: compact ? 99 : 134)
                                }
                            }
                            switch section {
                            case .practice:
                                Catalog(compact: compact, category: $category, select: begin)
                            case .journal:
                                JournalList(search: $search, select: { openEntry = $0 }, begin: begin)
                            case .help:
                                Help(select: begin)
                            case .sync:
                                SyncPanel()
                            }
                        }
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.horizontal, compact ? 20 : 49)
                        .padding(.top, compact ? 6 : 32)
                        .padding(.bottom, 32)
                        .frame(maxWidth: .infinity)
                    }.id(section)
                }
            }
            if compact {
                HStack(spacing: 0) { tabs }
                    .padding(.vertical, 6)
                    .background(.white).overlay(alignment: .top) { Divider() }
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .foregroundStyle(Color.ink).tint(.berry)
        .sheet(item: $openEntry) { item in
            Session(entry: item).environmentObject(journal)
                #if os(macOS)
                .frame(width: 615, height: 630)
                #endif
        }
        .alert("Дневник", isPresented: Binding(get: { journal.warning != nil && openEntry == nil },
                                             set: { if !$0 { journal.warning = nil } })) {
            Button("Закрыть") { journal.warning = nil }
        } message: { Text(journal.warning ?? "") }
        .preferredColorScheme(.light)
    }
    func begin(_ practice: Practice) {
        openEntry = journal.draft(for: practice) ?? Entry(practice)
    }
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 9) {
            Logo().padding(.leading, 10).padding(.bottom, 30)
            tabs
            Spacer()
            HStack(spacing: 7) {
                Image(systemName: "lock")
                Text("Хранится на Mac")
            }.font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                .padding(.leading, 12).padding(.bottom, 22)
        }
        .padding(.horizontal, 15).padding(.top, 34)
        .frame(width: 214)
        .background(Color(0xFEF3F6).ignoresSafeArea())
        .overlay(alignment: .trailing) { Rectangle().fill(Color.edge).frame(width: 1) }
    }
    var tabs: some View {
        ForEach(SectionID.allCases, id: \.self) { tab in
            let active = tab == section
            Button { section = tab } label: {
                let layout = compact ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Image(systemName: tab.icon + (active && tab != .sync ? ".fill" : "")).font(.system(size: compact ? 19 : 17))
                        .frame(width: 22)
                    Text(tab == .sync && compact ? "Связь" : tab.rawValue).font(.system(size: compact ? 12 : 15, weight: active ? .semibold : .medium))
                }
                .foregroundStyle(active ? Color.berry : Color.secondaryInk)
                .padding(.horizontal, compact ? 0 : 14)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: compact ? .center : .leading)
                .background(active && !compact ? Color(0xFBE5EC) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(Press()).accessibilityAddTraits(active ? .isSelected : [])
        }
    }
}

struct Catalog: View {
    @EnvironmentObject var journal: Journal
    var compact: Bool
    @Binding var category: Category?
    var select: (Practice) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: compact ? 14 : 26) {
                ForEach([nil] + Category.allCases.map { Optional($0) }, id: \.self) { item in
                    let active = category == item
                    Button { category = item } label: {
                        Text(item?.rawValue ?? "Все").font(.system(size: compact ? 14 : 16, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.berry : Color.secondaryInk)
                            .frame(minHeight: 44)
                            .overlay(alignment: .bottom) {
                                if active { Rectangle().fill(Color.berry).frame(height: 2) }
                            }
                    }.buttonStyle(Press()).accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            Divider()
            ForEach(Practice.all.filter { category == nil || $0.category == category }) { practice in
                Button { select(practice) } label: {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(practice.title).font(.system(size: 17, weight: .medium))
                            Text(practice.id == .diary ? "Взглянуть на ситуацию с другой стороны" : practice.subtitle)
                                .font(.system(size: 14)).foregroundStyle(Color.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        if let draft = journal.draft(for: practice) {
                            Label("Шаг \(draft.index + 1)", systemImage: "pencil")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.berry).fixedSize()
                        } else {
                            Text("\(practice.minutes) мин").font(.system(size: 13))
                                .foregroundStyle(Color.secondaryInk).fixedSize()
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.secondaryInk)
                    }
                    .padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(Press())
                Divider()
            }
        }
    }
}

struct PageScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        #if ARTWORK
        Color.clear.overlay(alignment: .top) {
            content().fixedSize(horizontal: false, vertical: true)
        }.clipped()
        #else
        ScrollView { content() }
        #endif
    }
}
