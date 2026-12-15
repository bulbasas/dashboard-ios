import DashKit
import Observation
import SwiftUI

struct TaskItem: Identifiable, Equatable {
    let id: Int
    let json: JSON

    init?(_ json: JSON) {
        guard let id = json["id"].int else { return nil }
        self.id = id
        self.json = json
    }

    var title: String { json["title"].string ?? "Be pavadinimo" }
    var status: String { json["status"].string ?? "inbox" }
    var inFocus: Bool { json["in_focus"].bool }
    var priority: Int { json["priority"].int ?? 3 }
    var area: String? { json["area"].string }
    var overdue: Bool { json["due_flag"].string == "overdue" }

    /// Area, project, dates: the second line of a row.
    func details(area showArea: Bool = true) -> String {
        var parts: [String] = []
        if showArea, let area = json["area_name"].string { parts.append([json["area_emoji"].string, area].compactMap { $0 }.joined(separator: " ")) }
        if let project = json["project"].string { parts.append(project) }
        if let due = json["due"].string { parts.append("iki \(Self.short(due))") }
        if let when = json["when"].string { parts.append([Self.short(when), json["when_time"].string].compactMap { $0 }.joined(separator: " ")) }
        if let minutes = json["estimate_min"].int { parts.append(Fmt.minutes(minutes)) }
        if let who = json["waiting_on"].string { parts.append("laukiama: \(who)") }
        if json["repeat"].string != nil { parts.append("↻") }
        return parts.joined(separator: " · ")
    }

    /// "2026-12-09" as "šiandien", "rytoj" or "12-09".
    static func short(_ day: String) -> String {
        let today = Day.today()
        if day == today { return "šiandien" }
        if day == Day.shifted(today, by: 1) { return "rytoj" }
        if day == Day.shifted(today, by: -1) { return "vakar" }
        return day.hasPrefix(today.prefix(4)) ? String(day.dropFirst(5)) : day
    }
}

/// What was just done, with the way back.
struct TaskToast: Equatable {
    let text: String
    let undo: String?
    /// The row the change took away.
    var row: Int?
    let stamp = Date()
}

/// Every change of a task goes through here: the screens reload when `version` grows, and the last change can be undone.
@MainActor
@Observable
final class TaskCenter {
    private(set) var version = 0
    private(set) var toast: TaskToast?
    var problem: String?
    /// The task whose card is open.
    var opened: Int?
    /// Changed here: such rows hide at once and stay hidden until a list comes that knows of the change.
    private var rows = HiddenRows()

    func hides(_ id: Int) -> Bool {
        rows.contains(id)
    }

    func changed() {
        version += 1
    }

    /// Loads the lists of a screen. When all of them have come fresh, the rows changed before the question show as the lists have them.
    func refresh(_ lists: [Resource], _ load: () async -> Void) async {
        let known = version
        let began = Date()
        await load()
        guard lists.allSatisfy({ $0.isFresh(since: began) }) else { return }
        withAnimation { rows.fresh(known) }
    }

    /// Puts a change on the bar. One that altered nothing has no way back and does not take the place of one that has.
    func say(_ text: String, undo: String?, row: Int? = nil) {
        if undo == nil && toast?.undo != nil { return }
        toast = TaskToast(text: text, undo: undo, row: row)
    }

    func hush() {
        toast = nil
    }

    /// Runs a change; `hide` takes the row away before the server answers. False: it did not get through.
    @discardableResult
    func run(_ text: String, hide: Int? = nil, model: AppModel, _ work: (API) async throws -> JSON) async -> Bool {
        guard let api = model.api else { return false }
        if let hide { withAnimation { rows.hide(hide) } }
        do {
            let answer = try await work(api)
            say(text, undo: answer["undo_id"].string, row: hide)
            version += 1
            if let hide { rows.confirm(hide, version: version) }
            return true
        } catch APIError.unauthorized {
            model.expire()
        } catch {
            if let hide { withAnimation { rows.show(hide) } }
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
        }
        return false
    }

    @discardableResult
    func complete(_ item: TaskItem, model: AppModel) async -> Bool {
        await run("Atlikta: \(item.title)", hide: item.id, model: model) { api in
            try await api.send("POST", "/api/tasks/complete", body: ["ids": [item.id]])
        }
    }

    @discardableResult
    func patch(_ id: Int, _ fields: [String: Any], text: String, hide: Bool = false, model: AppModel) async -> Bool {
        await run(text, hide: hide ? id : nil, model: model) { api in
            try await api.send("PATCH", "/api/tasks/\(id)", body: fields)
        }
    }

    /// A closed task goes back to work. The next one of a repeating task, if it is already there, stays.
    @discardableResult
    func reopen(_ item: TaskItem, model: AppModel) async -> Bool {
        await run("Grąžinta: \(item.title)", hide: item.id, model: model) { api in
            let path = "/api/tasks/\(item.id)"
            do {
                return try await api.send("PATCH", path, body: ["status": "todo"])
            } catch APIError.server(409, _) where item.inFocus {
                // Others took its place among the main ones of today: it comes back as an ordinary one.
                return try await api.send("PATCH", path, body: ["status": "todo", "focus": false])
            }
        }
    }

    func undo(model: AppModel) async {
        guard let api = model.api, let last = toast, let id = last.undo else { return }
        toast = nil
        do {
            try await api.send("POST", "/api/tasks/undo", body: ["undo_id": id])
            if let row = last.row { rows.show(row) }
            changed()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko atšaukti"
        }
    }
}

/// The bar with the last change and "Undo"; goes away by itself.
struct TaskToastBar: View {
    @Environment(TaskCenter.self) private var center
    @Environment(AppModel.self) private var model

    var body: some View {
        if let toast = center.toast {
            NoticeBar(text: toast.text, action: toast.undo == nil ? nil : "Atšaukti") {
                Task { await center.undo(model: model) }
            }
            .task(id: toast) {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { withAnimation { center.hush() } }
            }
        }
    }
}

private struct OpenedTask: Identifiable {
    let id: Int
}

/// What a screen with tasks needs around it: the bar with the last change, the card of a task, the words about a failure.
private struct TaskDesk: ViewModifier {
    let center: TaskCenter

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) { TaskToastBar() }
            .animation(.snappy, value: center.toast)
            .environment(center)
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

extension View {
    func taskDesk(_ center: TaskCenter) -> some View {
        modifier(TaskDesk(center: center))
    }
}

/// One task in a list: a tick that answers the finger, swipes for the usual moves, a long press for the rest.
struct TaskRow: View {
    @Environment(TaskCenter.self) private var center
    @Environment(AppModel.self) private var model
    let item: TaskItem
    var showArea = true
    var closed = false
    /// Tapped a moment ago: the tick turns over before the server answers.
    @State private var ticked = false

    private var done: Bool { closed != ticked }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Button {
                guard !ticked else { return }
                withAnimation(.snappy) { ticked = true }
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    if closed {
                        await center.reopen(item, model: model)
                    } else {
                        await center.complete(item, model: model)
                    }
                    ticked = false
                }
            } label: {
                // A finger needs 44 points; the text beside it is moved down to the middle of the circle.
                Image(systemName: done ? "checkmark.circle.fill" : item.status == "doing" ? "circle.dotted.circle" : "circle")
                    .font(.title2)
                    .foregroundStyle(done ? Color.green : tint)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: ticked)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.success, trigger: ticked) { _, now in now }
            .accessibilityLabel(closed ? "Grąžinti: \(item.title)" : "Atlikta: \(item.title)")
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .strikethrough(done)
                    .foregroundStyle(done ? .secondary : .primary)
                let details = item.details(area: showArea)
                if !details.isEmpty {
                    Text(details).font(.footnote).foregroundStyle(item.overdue ? Color.red : Color.secondary)
                }
            }
            .padding(.top, 11)
            Spacer(minLength: 0)
            if item.inFocus {
                Image(systemName: "star.fill").font(.footnote).foregroundStyle(Theme.amber).accessibilityLabel("Svarbiausia").padding(.top, 14)
            }
        }
        // The circle brings its own margins.
        .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 8, trailing: 16))
        .contentShape(Rectangle())
        .onTapGesture { center.opened = item.id }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if closed {
                Button("Grąžinti", systemImage: "arrow.uturn.backward") { Task { await center.reopen(item, model: model) } }.tint(.orange)
            } else {
                Button("Atlikta", systemImage: "checkmark") { Task { await center.complete(item, model: model) } }.tint(.green)
            }
        }
        .swipeActions(edge: .trailing) {
            if !closed {
                Button("Rytoj", systemImage: "sunrise") { move(["when": "tomorrow", "status": "todo"], "Perkelta į rytojų", hide: true) }.tint(.indigo)
                if item.json["when"].string != Day.today() {
                    Button("Šiandien", systemImage: "sun.max") { move(["when": "today", "status": "todo"], "Perkelta į šiandieną") }.tint(.orange)
                }
                Button(item.inFocus ? "Nebe svarbiausia" : "Svarbiausia", systemImage: item.inFocus ? "star.slash" : "star") {
                    move(["focus": !item.inFocus], item.inFocus ? "Nuimta nuo svarbiausių" : "Svarbiausia šiandien")
                }
                .tint(Theme.amber)
            }
        }
        .contextMenu {
            if closed {
                Button("Grąžinti į darbus", systemImage: "arrow.uturn.backward") { Task { await center.reopen(item, model: model) } }
                Button("Atidaryti", systemImage: "doc.text") { center.opened = item.id }
            } else {
                Button("Daroma dabar", systemImage: "play.circle") { move(["status": "doing"], "Daroma") }
                Button("Kada nors", systemImage: "moon.zzz") { move(["status": "someday"], "Atidėta kada nors", hide: true) }
                Menu("Prioritetas") {
                    ForEach(1...3, id: \.self) { n in
                        Button("P\(n)" + (item.priority == n ? " ✓" : "")) { move(["priority": n], "Prioritetas P\(n)") }
                    }
                }
                Button("Atidaryti", systemImage: "square.and.pencil") { center.opened = item.id }
            }
        }
    }

    private var tint: Color {
        switch item.priority {
        case 1: return .red
        case 2: return .orange
        default: return .secondary
        }
    }

    private func move(_ fields: [String: Any], _ text: String, hide: Bool = false) {
        Task { await center.patch(item.id, fields, text: text, hide: hide, model: model) }
    }
}
