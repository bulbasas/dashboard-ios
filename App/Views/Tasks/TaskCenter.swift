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
    /// It is in the queue of Claude: no day, no place among the main ones.
    var isClaude: Bool { json["queue"].string == "claude" }

    /// Area, project, dates: the second line of a row.
    func details(area showArea: Bool = true, project showProject: Bool = true) -> String {
        var parts: [String] = []
        if isClaude, let number = json["board_id"].string { parts.append(number) }
        if showArea, let area = json["area_name"].string { parts.append([json["area_emoji"].string, area].compactMap { $0 }.joined(separator: " ")) }
        if showProject, let project = json["project"].string { parts.append(project) }
        if let due = json["due"].string { parts.append("iki \(Self.short(due))") }
        if let when = json["when"].string { parts.append([Self.short(when), json["when_time"].string].compactMap { $0 }.joined(separator: " ")) }
        if let minutes = json["estimate_min"].int { parts.append(Fmt.minutes(minutes)) }
        if status == "cancelled" { parts.append("atšaukta") }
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
    /// The changes to take back, the last one first.
    let undo: [String]
    /// The rows the change took away or moved.
    var rows: [Int] = []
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
    /// The cards moved on the board and not yet seen there by a list.
    private(set) var moves = BoardMoves()
    /// What the server can do, as its overview said last.
    private(set) var features = ServerFeatures()
    private var probed = false
    private var learned = false

    func hides(_ id: Int) -> Bool {
        rows.contains(id)
    }

    /// `fresh`: it came just now. A saved copy only helps until the server has said something.
    func learn(overview: JSON, fresh: Bool = true) {
        guard !overview.isNull, fresh || !learned else { return }
        learned = learned || fresh
        features.learn(overview: overview)
    }

    /// Asks the server now what it can do: before a word an older one would refuse.
    func ask(_ api: API) async throws -> ServerFeatures {
        learn(overview: try await api.run(TaskCalls.overview))
        return features
    }

    /// The board of the server answered, or turned out not to be there.
    func learn(board: Bool) {
        learned = true
        features.learn(board: board)
    }

    func changed() {
        version += 1
    }

    /// Loads the lists of a screen. When all of them have come fresh, the rows changed before the question show as the lists have them.
    /// Gives the version the lists are of, or nothing when one of them did not come.
    @discardableResult
    func refresh(_ lists: [Resource], _ load: () async -> Void) async -> Int? {
        let known = version
        let began = Date()
        await load()
        guard lists.allSatisfy({ $0.isFresh(since: began) }) else { return nil }
        withAnimation { rows.fresh(known) }
        return known
    }

    /// A board of this version came with these cards.
    func landed(_ version: Int, _ ids: [Int]) {
        withAnimation { moves.fresh(version, ids) }
    }

    /// Asks once whether the server has the board, for the screens that do not show it.
    func probe(model: AppModel) async {
        guard let api = model.api, !probed else { return }
        _ = await hasBoard(api)
    }

    /// None: it cannot be told now. Only "I do not know this" means that there is no board, a server in trouble does not.
    func hasBoard(_ api: API) async -> Bool? {
        if features.projects { return true }
        if probed { return false }
        do {
            _ = try await api.run(TaskCalls.board(.me, project: 0))
            learn(board: true)
            return true
        } catch {
            guard Resource.isUnknown(error) else { return nil }
            probed = true
            return false
        }
    }

    /// Puts a change on the bar. One that altered nothing has no way back and does not take the place of one that has.
    func say(_ text: String, undo: String?, row: Int? = nil) {
        say(text, undo: undo.map { [$0] } ?? [], rows: row.map { [$0] } ?? [])
    }

    func say(_ text: String, undo: [String], rows: [Int]) {
        if undo.isEmpty && toast?.undo.isEmpty == false { return }
        toast = TaskToast(text: text, undo: undo, rows: rows)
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
            let answer = try await api.send("POST", "/api/tasks/complete", body: ["ids": [item.id]])
            if TaskCalls.tickedNothing(answer) {
                self.changed()
                throw APIError.server(409, "Užduotis jau buvo uždaryta kitur")
            }
            return answer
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
            } catch APIError.refused(let refusal) where refusal.code == "limit_focus" {
                // Others took its place among the main ones of today: it comes back as an ordinary one.
                return try await api.send("PATCH", path, body: ["status": "todo", "focus": false])
            }
        }
    }

    func undo(model: AppModel) async {
        guard let api = model.api, let last = toast, !last.undo.isEmpty else { return }
        // The next move of the card is on its way: taking the last one back now would mix the two.
        guard !last.rows.contains(where: moves.isBusy) else { return }
        toast = nil
        var undone = false
        moves.hold(last.rows)
        defer { withAnimation { moves.release(last.rows, undone: undone) } }
        do {
            for id in last.undo { _ = try await api.run(TaskCalls.undo(id)) }
            last.rows.forEach { rows.show($0) }
            undone = true
        } catch APIError.unauthorized {
            model.expire()
            return
        } catch APIError.refused(let refusal) {
            problem = "Nepavyko atšaukti. \(refusal.undoText)"
        } catch {
            problem = "Nepavyko atšaukti. \(Self.words(error))"
        }
        // Also after a failure: a part of the changes may be back.
        changed()
    }

    static func words(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
    }

    enum MoveOutcome: Equatable {
        case done
        case failed(String)
        /// Changed elsewhere: the task as it is now, and the words about it.
        case stale(BoardCard, String)
        /// Too many are being done: one of these has to give way.
        case full(Refusal)
    }

    /// Moves a card: it stands in the new column at once and goes back when the server says no.
    func move(_ card: BoardCard, to column: BoardColumn, _ fields: JSON, model: AppModel) async -> MoveOutcome {
        guard let api = model.api, !moves.isBusy(card.id) else { return .failed("Ši užduotis dar perkeliama") }
        withAnimation(.snappy) { moves.start(card.id, to: column) }
        do {
            let (answer, left) = try await send(card, fields, api)
            version += 1
            moves.confirm(card.id, version: version, card: BoardCard(answer["item"]))
            say("\(card.number ?? card.title) → \(column.title)" + (left ? ", nebe tarp svarbiausių" : ""), undo: answer["undo_id"].string, row: card.id)
            return .done
        } catch APIError.unauthorized {
            moves.drop(card.id)
            model.expire()
            return .failed("Prisijungimas nebegalioja")
        } catch {
            var refusal: Refusal?
            if case APIError.refused(let answer) = error { refusal = answer }
            // A lost answer may hide a change that got through: the lists come anew.
            changed()
            withAnimation(.snappy) {
                if let now = refusal?.now, now.id == card.id { moves.settle(now, version: version) } else { moves.drop(card.id) }
            }
            if let refusal, let now = refusal.now, now.id == card.id { return .stale(now, refusal.text) }
            if let refusal, refusal.code == "limit_doing", refusal.choices.contains(where: { $0.id != card.id }) { return .full(refusal) }
            return .failed(Self.words(error))
        }
    }

    /// A server without moves of its own takes the same as a change of the task.
    /// When others took the place of a task among the main ones of today, it comes back as an ordinary one: then `left` is true.
    private func send(_ card: BoardCard, _ fields: JSON, _ api: API) async throws -> (answer: JSON, left: Bool) {
        do {
            return (try await api.run(TaskCalls.move(card, fields)), false)
        } catch APIError.refused(let refusal) where refusal.code == "limit_focus" {
            var knows = false
            do {
                knows = try await ask(api).moveFocus
            } catch APIError.unauthorized {
                throw APIError.unauthorized
            } catch {
                // Without an answer about what it can do: the change of a task works on every server.
            }
            return (try await api.run(knows ? TaskCalls.move(card, fields, leavesFocus: true) : TaskCalls.moveOutOfFocus(card, fields)), true)
        } catch APIError.server(404, _), APIError.server(405, _) {
            do {
                return (try await api.run(TaskCalls.changeTask(card.id, fields)), false)
            } catch APIError.refused(let refusal) where refusal.code == "limit_focus" {
                return (try await api.run(TaskCalls.changeTask(card.id, fields.merging(.object(["focus": .bool(false)])))), true)
            }
        }
    }

    /// The tasks go together, and one by one where the server has no link of many.
    private static func link(_ tasks: [Int], _ project: Int?, _ api: API, through: ([Int], JSON) -> Void) async throws {
        var rest = tasks[...]
        while !rest.isEmpty {
            let part = Array(rest.prefix(TaskCalls.linkedAtOnce))
            do {
                through(part, try await api.run(TaskCalls.link(tasks: part, project: project)))
            } catch APIError.server(404, _), APIError.server(405, _) {
                for id in part { through([id], try await api.run(TaskCalls.link(task: id, project: project))) }
            }
            rest = rest.dropFirst(part.count)
        }
    }

    /// Links tasks to a project, or takes them out of theirs. Gives the ones that got through, and what stopped the rest.
    func link(_ tasks: [Int], to project: Int?, text: String, hide: Bool = false, model: AppModel) async -> (linked: [Int], problem: String?) {
        guard let api = model.api else { return ([], nil) }
        var linked: [Int] = []
        var undo: [String] = []
        var problem: String?
        if hide { withAnimation { tasks.forEach { rows.hide($0) } } }
        do {
            try await Self.link(tasks, project, api) { part, answer in
                linked += part
                if let step = answer["undo_id"].string { undo.insert(step, at: 0) }
            }
        } catch APIError.unauthorized {
            model.expire()
            return (linked, "Prisijungimas nebegalioja")
        } catch {
            problem = Self.words(error)
        }
        version += 1
        if hide {
            withAnimation {
                for id in tasks {
                    if linked.contains(id) { rows.confirm(id, version: version) } else { rows.show(id) }
                }
            }
        }
        if !linked.isEmpty { say(linked.count == tasks.count ? text : "\(text): \(linked.count) iš \(tasks.count)", undo: undo, rows: linked) }
        return (linked, problem)
    }
}

/// The bar with the last change and "Undo"; goes away by itself.
struct TaskToastBar: View {
    @Environment(TaskCenter.self) private var center
    @Environment(AppModel.self) private var model

    var body: some View {
        if let toast = center.toast {
            NoticeBar(text: toast.text, action: toast.undo.isEmpty ? nil : "Atšaukti") {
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
    /// In the list of a project: takes the task out of it.
    var detach: (() -> Void)?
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
                let details = item.details(area: showArea, project: detach == nil)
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
            if let detach { Button("Atrišti", systemImage: "folder.badge.minus", action: detach).tint(.gray) }
            if !closed && !item.isClaude {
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
                if !item.isClaude || center.features.claudeStages {
                    Button(item.isClaude ? "Idėja" : "Kada nors", systemImage: "moon.zzz") { move(["status": "someday"], "Atidėta kada nors", hide: true) }
                }
                Menu("Prioritetas") {
                    ForEach(1...3, id: \.self) { n in
                        Button("P\(n)" + (item.priority == n ? " ✓" : "")) { move(["priority": n], "Prioritetas P\(n)") }
                    }
                }
                Button("Atidaryti", systemImage: "square.and.pencil") { center.opened = item.id }
            }
            if let detach { Button("Atrišti nuo projekto", systemImage: "folder.badge.minus", action: detach) }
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
