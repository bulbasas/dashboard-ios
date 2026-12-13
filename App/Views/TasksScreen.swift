import DashKit
import SwiftUI

/// The lists of the server; the names are the ones of the web app.
enum TaskList: String, CaseIterable, Identifiable {
    case today, inbox, next, week, overdue, waiting, someday, recurring, all, done

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Mano diena"
        case .inbox: return "Gautieji"
        case .next: return "Kiti veiksmai"
        case .week: return "Savaitė"
        case .overdue: return "Vėluoja"
        case .waiting: return "Laukiama"
        case .someday: return "Kada nors"
        case .recurring: return "Pasikartojančios"
        case .all: return "Visos"
        case .done: return "Atlikta"
        }
    }

    var symbol: String {
        switch self {
        case .today: return "sun.max"
        case .inbox: return "tray"
        case .next: return "arrow.right.circle"
        case .week: return "calendar"
        case .overdue: return "exclamationmark.circle"
        case .waiting: return "hourglass"
        case .someday: return "moon.zzz"
        case .recurring: return "repeat"
        case .all: return "list.bullet"
        case .done: return "checkmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .today: return .orange
        case .inbox: return .blue
        case .overdue: return .red
        case .waiting: return .purple
        case .someday: return .indigo
        case .done: return .green
        default: return Theme.accent
        }
    }
}

/// The three faces of the tasks: the day, the wheel of the areas of life, the lists.
struct TasksScreen: View {
    private enum Mode: String, CaseIterable {
        case day = "Diena", wheel = "Ratas", lists = "Sąrašai"
    }

    @Environment(AppModel.self) private var model
    @State private var center = TaskCenter()
    @State private var mode = Mode.day
    @State private var adding = false
    @State private var addArea: String?

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .day: DayBoard()
                case .wheel: WheelScreen { area in addArea = area; adding = true }
                case .lists: ListsScreen()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Rodinys", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 280)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Nauja užduotis", systemImage: "plus") { addArea = nil; adding = true }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { TaskToastBar() }
        .animation(.snappy, value: center.toast)
        .environment(center)
        .sheet(isPresented: $adding) {
            QuickAddSheet(today: mode == .day, area: addArea).environment(center)
        }
        .sheet(item: Binding(get: { center.opened.map(OpenedTask.init) }, set: { center.opened = $0?.id })) { task in
            TaskDetailSheet(id: task.id).environment(center)
        }
        .alert("Nepavyko", isPresented: Binding(get: { center.problem != nil }, set: { if !$0 { center.problem = nil } })) {
            Button("Gerai", role: .cancel) {}
        } message: {
            Text(center.problem ?? "")
        }
    }
}

private struct OpenedTask: Identifiable {
    let id: Int
}

/// Today: the main ones, what is being done, the rest; a ring that closes as the day gets done.
struct DayBoard: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    @State private var answer = Resource()
    @State private var done = Resource()

    private var items: [TaskItem] {
        answer.json["items"].array.compactMap(TaskItem.init).filter { !center.hidden.contains($0.id) }
    }

    /// Closed today, by the clock of this iPhone.
    private var closedToday: [TaskItem] {
        let today = Day.today()
        return done.json["items"].array.compactMap(TaskItem.init).filter { item in
            item.json["closed_at"].string.flatMap(Stamp.date).map { Day.string($0) == today } ?? false
        }
    }

    var body: some View {
        let open = items
        let closed = closedToday
        let focus = open.filter(\.inFocus)
        let doing = open.filter { !$0.inFocus && $0.status == "doing" }
        let rest = open.filter { !$0.inFocus && $0.status != "doing" }
        List {
            if answer.problem != nil || (answer.json.isNull && answer.loading) {
                Freshness(resource: answer).listRowBackground(Color.clear)
            }
            if !answer.json.isNull {
                Section {
                    DayHeader(open: open, closed: closed.count)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                section("Svarbiausia", "star.fill", Theme.amber, focus)
                section("Daroma", "play.circle.fill", .blue, doing)
                section(focus.isEmpty && doing.isEmpty ? "Šiandien" : "Kita šiandien", "sun.max.fill", .orange, rest)
                if !closed.isEmpty {
                    Section {
                        DisclosureGroup("Atlikta šiandien: \(closed.count)") {
                            ForEach(closed) { TaskRow(item: $0, closed: true) }
                        }
                    }
                }
            }
        }
        .refreshable { await load() }
        .task(id: center.version) { await load() }
    }

    @ViewBuilder private func section(_ title: String, _ symbol: String, _ tint: Color, _ list: [TaskItem]) -> some View {
        if !list.isEmpty {
            Section {
                ForEach(list) { TaskRow(item: $0) }
            } header: {
                Label(title, systemImage: symbol).foregroundStyle(tint)
            }
        }
    }

    private func load() async {
        async let first: Void = answer.load("/api/tasks", ["view": "today", "limit": "200"], model: model)
        async let second: Void = done.load("/api/tasks", ["view": "done", "limit": "100"], model: model)
        _ = await (first, second)
    }
}

private struct DayHeader: View {
    let open: [TaskItem]
    let closed: Int

    var body: some View {
        let total = open.count + closed
        let minutes = open.compactMap { $0.json["estimate_min"].int }.reduce(0, +)
        let allDone = total > 0 && open.isEmpty
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 10)
                Circle()
                    .trim(from: 0, to: total == 0 ? 0 : CGFloat(closed) / CGFloat(total))
                    .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(duration: 0.6), value: closed)
                Image(systemName: allDone ? "party.popper.fill" : "sun.max.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.gradient)
                    .symbolEffect(.bounce, value: allDone)
            }
            .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                Text(total == 0 ? "Diena laisva" : allDone ? "Diena uždaryta" : "\(closed) iš \(total)")
                    .font(.title2.weight(.semibold))
                    .contentTransition(.numericText())
                Text(total == 0 ? "Pridėk, ką nori nuveikti šiandien" : allDone ? "Viskas, kas buvo numatyta, padaryta" : minutes > 0 ? "Liko apie \(Fmt.minutes(minutes))" : "Liko \(open.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Times as the server writes them.
enum Stamp {
    static func date(_ text: String) -> Date? {
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return full.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

/// The smart lists, the areas and the projects.
struct ListsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    @State private var overview = Resource()
    @State private var areas = Resource()
    @State private var projects = Resource()
    @State private var triage = false

    var body: some View {
        let counts = overview.json["counts"]
        List {
            Section {
                ForEach(TaskList.allCases) { list in
                    NavigationLink {
                        TaskListView(title: list.title, symbol: list.symbol, query: ["view": list.rawValue], closed: list == .done, triage: list == .inbox)
                    } label: {
                        HStack {
                            Label { Text(list.title) } icon: { Image(systemName: list.symbol).foregroundStyle(list.tint) }
                            Spacer()
                            if let n = counts[list.rawValue].int, n > 0, list != .done {
                                Text("\(n)").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
            }
            if (counts["inbox"].int ?? 0) > 0 {
                Section {
                    Button {
                        triage = true
                    } label: {
                        Label("Surūšiuoti gautuosius: \(counts["inbox"].int ?? 0)", systemImage: "rectangle.stack")
                    }
                }
            }
            let areaList = areas.json["items"].array.filter { !$0["archived"].bool }
            if !areaList.isEmpty {
                Section("Sritys") {
                    ForEach(Array(areaList.enumerated()), id: \.offset) { _, area in
                        NavigationLink {
                            TaskListView(title: area["name"].string ?? "", symbol: "circle.grid.2x2", query: ["view": "all", "area": area["code"].string ?? ""], showArea: false)
                        } label: {
                            HStack {
                                Text(area["emoji"].string ?? "•")
                                Text(area["name"].string ?? "")
                                Spacer()
                                if let late = area["overdue_tasks"].int, late > 0 {
                                    Text("\(late)").foregroundStyle(.red).monospacedDigit()
                                }
                                Text("\(area["open_tasks"].int ?? 0)").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
            }
            let projectList = projects.json["items"].array
            if !projectList.isEmpty {
                Section("Projektai") {
                    ForEach(Array(projectList.enumerated()), id: \.offset) { _, project in
                        NavigationLink {
                            ProjectView(id: project["id"].int ?? 0, title: project["title"].string ?? "")
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(project["title"].string ?? "")
                                Text([project["area_name"].string, ProjectView.status(project["status"].string), project["due"].string.map { "iki \($0)" }]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .refreshable { await load() }
        .task(id: center.version) { await load() }
        .fullScreenCover(isPresented: $triage) {
            TriageScreen().environment(center)
        }
    }

    private func load() async {
        async let a: Void = overview.load("/api/tasks/overview", model: model)
        async let b: Void = areas.load("/api/tasks/areas", model: model)
        async let c: Void = projects.load("/api/tasks/projects", ["status": "open"], model: model)
        _ = await (a, b, c)
    }
}

/// One list of tasks, whatever the question to the server was.
struct TaskListView: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    let title: String
    let symbol: String
    let query: [String: String]
    var showArea = true
    var closed = false
    var triage = false
    @State private var answer = Resource()
    @State private var sorting = false

    private var items: [TaskItem] {
        answer.json["items"].array.compactMap(TaskItem.init).filter { !center.hidden.contains($0.id) }
    }

    var body: some View {
        List {
            if answer.problem != nil || (answer.json.isNull && answer.loading) {
                Freshness(resource: answer).listRowBackground(Color.clear)
            }
            ForEach(items) { TaskRow(item: $0, showArea: showArea, closed: closed) }
        }
        .overlay {
            if items.isEmpty && !answer.json.isNull {
                ContentUnavailableView("Čia tuščia", systemImage: symbol)
            }
        }
        .navigationTitle(title)
        .toolbar {
            if triage && !items.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Rūšiuoti", systemImage: "rectangle.stack") { sorting = true }
                }
            }
        }
        .refreshable { await load() }
        .task(id: center.version) { await load() }
        .fullScreenCover(isPresented: $sorting) {
            TriageScreen().environment(center)
        }
    }

    private func load() async {
        await answer.load("/api/tasks", query.merging(["limit": "200"]) { a, _ in a }, model: model)
    }
}

/// A project: what it is for and its steps.
struct ProjectView: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    let id: Int
    let title: String
    @State private var answer = Resource()

    static func status(_ code: String?) -> String? {
        switch code {
        case "idea": return "idėja"
        case "plan": return "planas"
        case "active": return "vykdomas"
        case "paused": return "sustabdytas"
        case "done": return "baigtas"
        case "cancelled": return "atšauktas"
        default: return nil
        }
    }

    var body: some View {
        let project = answer.json["project"]
        let steps = answer.json["steps"].array.compactMap(TaskItem.init).filter { !center.hidden.contains($0.id) }
        let open = steps.filter { $0.json["closed_at"].string == nil }
        List {
            if answer.problem != nil || (answer.json.isNull && answer.loading) {
                Freshness(resource: answer).listRowBackground(Color.clear)
            }
            if !project.isNull {
                Section {
                    if !steps.isEmpty {
                        ProgressView(value: Double(steps.count - open.count), total: Double(steps.count)) {
                            Text("\(steps.count - open.count) iš \(steps.count) žingsnių")
                        }
                    }
                    if let outcome = project["outcome"].string { LabeledContent("Rezultatas", value: outcome) }
                    if let why = project["why"].string { LabeledContent("Kodėl", value: why) }
                    if let due = project["due"].string { LabeledContent("Terminas", value: due) }
                    if let status = Self.status(project["status"].string) { LabeledContent("Būsena", value: status) }
                }
                Section("Žingsniai") {
                    ForEach(open) { TaskRow(item: $0, showArea: false) }
                    ForEach(steps.filter { $0.json["closed_at"].string != nil }) { TaskRow(item: $0, showArea: false, closed: true) }
                }
            }
        }
        .navigationTitle(title)
        .refreshable { await load() }
        .task(id: center.version) { await load() }
    }

    private func load() async {
        await answer.load("/api/tasks/projects/\(id)", model: model)
    }
}
