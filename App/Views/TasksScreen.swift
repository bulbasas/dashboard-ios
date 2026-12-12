import DashKit
import SwiftUI

/// The lists of the server; the names are the ones of the web app.
enum TaskList: String, CaseIterable, Identifiable {
    case today, inbox, next, week, waiting, someday, all, done

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Mano diena"
        case .inbox: return "Gautieji"
        case .next: return "Kiti veiksmai"
        case .week: return "Savaitė"
        case .waiting: return "Laukiama"
        case .someday: return "Kada nors"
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
        case .waiting: return "hourglass"
        case .someday: return "moon.zzz"
        case .all: return "list.bullet"
        case .done: return "checkmark.circle"
        }
    }
}

struct TaskItem: Identifiable {
    let id: Int
    let json: JSON

    init?(_ json: JSON) {
        guard let id = json["id"].int else { return nil }
        self.id = id
        self.json = json
    }

    var title: String { json["title"].string ?? "Be pavadinimo" }

    /// Area, project, dates: the second line of a row.
    var details: String {
        var parts: [String] = []
        if let area = json["area_name"].string { parts.append([json["area_emoji"].string, area].compactMap { $0 }.joined(separator: " ")) }
        if let project = json["project"].string { parts.append(project) }
        if let due = json["due"].string { parts.append("iki \(due)") }
        if let when = json["when"].string { parts.append([when, json["when_time"].string].compactMap { $0 }.joined(separator: " ")) }
        if let minutes = json["estimate_min"].int { parts.append(Fmt.minutes(minutes)) }
        if let who = json["waiting_on"].string { parts.append("laukiama: \(who)") }
        return parts.joined(separator: " · ")
    }
}

struct TasksScreen: View {
    @Environment(AppModel.self) private var model
    @State private var list = TaskList.today
    @State private var answer = Resource()
    @State private var adding = false
    @State private var problem: String?
    /// Ticked here, not yet confirmed by the server.
    @State private var closing: Set<Int> = []

    private var items: [TaskItem] {
        answer.json["items"].array.compactMap(TaskItem.init).filter { !closing.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                if answer.problem != nil || (answer.json.isNull && answer.loading) {
                    Freshness(resource: answer).listRowBackground(Color.clear)
                }
                ForEach(items) { item in
                    row(item)
                }
            }
            .overlay {
                if items.isEmpty && !answer.json.isNull {
                    ContentUnavailableView("Čia tuščia", systemImage: list.symbol, description: Text(list == .today ? "Šiandienai užduočių nėra" : ""))
                }
            }
            .navigationTitle(list.title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Sąrašas", selection: $list) {
                            ForEach(TaskList.allCases) { kind in
                                Label(kind.title, systemImage: kind.symbol).tag(kind)
                            }
                        }
                    } label: {
                        Label("Sąrašas", systemImage: "line.3.horizontal.decrease")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Nauja užduotis", systemImage: "plus") { adding = true }
                }
            }
            .refreshable { await load() }
            .task(id: list) { await load() }
            .sheet(isPresented: $adding) {
                NewTaskSheet(today: list == .today) { await load() }
            }
            .alert("Nepavyko", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("Gerai", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
    }

    private func row(_ item: TaskItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if list != .done {
                Button {
                    Task { await complete(item) }
                } label: {
                    Image(systemName: "circle").font(.title3).foregroundStyle(item.json["priority"].int == 1 ? Color.red : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Atlikta: \(item.title)")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).strikethrough(list == .done)
                if !item.details.isEmpty {
                    Text(item.details)
                        .font(.footnote)
                        .foregroundStyle(item.json["due_flag"].string == "overdue" ? Color.red : Color.secondary)
                }
            }
        }
        .swipeActions(edge: .trailing) {
            if list != .done {
                Button("Atlikta", systemImage: "checkmark") { Task { await complete(item) } }.tint(.green)
            }
        }
    }

    private func load() async {
        await answer.load("/api/tasks", ["view": list.rawValue, "limit": "200"], model: model)
        closing = []
    }

    private func complete(_ item: TaskItem) async {
        guard let api = model.api, !closing.contains(item.id) else { return }
        withAnimation { _ = closing.insert(item.id) }
        do {
            try await api.send("POST", "/api/tasks/complete", body: ["ids": [item.id]])
            await load()
        } catch {
            _ = withAnimation { closing.remove(item.id) }
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
        }
    }
}

struct NewTaskSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var today: Bool
    @State private var busy = false
    @State private var problem: String?
    @FocusState private var typing: Bool
    private let saved: () async -> Void

    init(today: Bool, saved: @escaping () async -> Void) {
        _today = State(initialValue: today)
        self.saved = saved
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Ką reikia padaryti?", text: $title, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($typing)
                    Toggle("Į šios dienos sąrašą", isOn: $today)
                } footer: {
                    Text(problem ?? (today ? "" : "Užduotis atsiras gautuosiuose."))
                        .foregroundStyle(problem == nil ? Color.secondary : Color.red)
                }
            }
            .navigationTitle("Nauja užduotis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Atšaukti") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Išsaugoti") { Task { await save() } }
                        .disabled(busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { typing = true }
        }
        .presentationDetents([.medium])
    }

    private func save() async {
        guard let api = model.api, !busy else { return }
        busy = true
        defer { busy = false }
        var task: [String: Any] = ["title": String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))]
        if today {
            task["status"] = "todo"
            task["when"] = "today"
        }
        do {
            let answer = try await api.send("POST", "/api/tasks", body: ["tasks": [task], "source": "manual"])
            if answer["created"].array.isEmpty, !answer["skipped"].array.isEmpty {
                problem = "Tokia užduotis jau yra"
                return
            }
            await saved()
            dismiss()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
        }
    }
}
