import DashKit
import SwiftUI

/// The areas of life, as the pickers need them.
struct AreaChoice: Identifiable, Equatable {
    let code: String
    let name: String
    let emoji: String

    var id: String { code }

    static func list(_ json: JSON) -> [AreaChoice] {
        json["items"].array.filter { !$0["archived"].bool }.compactMap { area in
            guard let code = area["code"].string else { return nil }
            return AreaChoice(code: code, name: area["name"].string ?? code, emoji: area["emoji"].string ?? "•")
        }
    }
}

/// A new task in one line: the marks are read while typing and shown as chips.
struct QuickAddSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var today: Bool
    @State private var area: String?
    @State private var areas = Resource()
    @State private var busy = false
    @State private var problem: String?
    @State private var leaving = false
    /// Saved or thrown away: there is no draft to keep any more.
    @State private var finished = false
    @Environment(\.scenePhase) private var scene
    @FocusState private var typing: Bool

    init(today: Bool, area: String? = nil) {
        _today = State(initialValue: today)
        _area = State(initialValue: area)
    }

    private var choices: [AreaChoice] { AreaChoice.list(areas.json) }
    private var draft: TaskDraft { TaskDraft(text: text, today: today, area: area) }
    private var dirty: Bool { !draft.isEmpty }

    private var parsed: QuickTask {
        var task = QuickParse.parse(text, areas: choices.map(\.code), today: Day.today())
        if task.area == nil { task.area = area }
        if task.when == nil && task.due == nil && today { task.when = Day.today() }
        return task
    }

    var body: some View {
        let task = parsed
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Ką reikia padaryti?", text: $text, axis: .vertical)
                    .font(.title3)
                    .lineLimit(1...4)
                    .focused($typing)
                    .submitLabel(.done)
                chips(task)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Toggle(isOn: $today) { Label("Šiandien", systemImage: "sun.max") }
                            .toggleStyle(.button)
                        ForEach(choices) { choice in
                            Toggle(isOn: Binding(get: { area == choice.code }, set: { area = $0 ? choice.code : nil })) {
                                Text("\(choice.emoji) \(choice.name)")
                            }
                            .toggleStyle(.button)
                        }
                    }
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
                Text(problem ?? "Supranta: rytoj, penktadienį, iki penktadienio, +3, 10:00, 15min, #sritis, !1")
                    .font(.footnote)
                    .foregroundStyle(problem == nil ? Color.secondary : Color.red)
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("Nauja užduotis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Atšaukti") {
                        if dirty { leaving = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Išsaugoti") { Task { await save(task) } }
                        .disabled(busy || task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task { await areas.load("/api/tasks/areas", model: model) }
            .onAppear {
                restore()
                typing = true
            }
            .interactiveDismissDisabled(dirty)
            .askToDiscard($leaving, keep: later, discard: {
                finished = true
                Drafts.task = nil
                dismiss()
            })
            .task(id: draft) {
                try? await Task.sleep(for: .milliseconds(800))
                if !Task.isCancelled { keep() }
            }
            .onChange(of: scene) { _, now in
                if now != .active { keep() }
            }
            .onDisappear(perform: keep)
        }
        .presentationDetents([.medium, .large])
    }

    /// Closes and leaves the draft for another time.
    private func later() {
        keep()
        dismiss()
    }

    private func keep() {
        if !finished { Drafts.task = dirty ? draft : nil }
    }

    /// The task that was not finished last time; an area chosen just now wins over the old one.
    private func restore() {
        guard text.isEmpty, let old = Drafts.task else { return }
        text = old.text
        today = old.today
        if area == nil { area = old.area }
    }

    @ViewBuilder private func chips(_ task: QuickTask) -> some View {
        let marks = Self.marks(task, choices)
        if !marks.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                        Label(mark.1, systemImage: mark.0)
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.accent.opacity(0.14), in: Capsule())
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private static func marks(_ task: QuickTask, _ choices: [AreaChoice]) -> [(String, String)] {
        var marks: [(String, String)] = []
        if let when = task.when { marks.append(("calendar", TaskItem.short(when) + (task.time.map { " \($0)" } ?? ""))) }
        if let due = task.due { marks.append(("flag", "iki " + TaskItem.short(due))) }
        if let choice = choices.first(where: { $0.code == task.area }) { marks.append(("circle.grid.2x2", "\(choice.emoji) \(choice.name)")) }
        if let priority = task.priority { marks.append(("exclamationmark", "P\(priority)")) }
        if let estimate = task.estimate { marks.append(("timer", Fmt.minutes(estimate))) }
        return marks
    }

    private func save(_ task: QuickTask) async {
        guard let api = model.api, !busy else { return }
        busy = true
        defer { busy = false }
        var body: [String: Any] = ["title": String(task.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))]
        if let when = task.when { body["when"] = when }
        if let time = task.time { body["when_time"] = time }
        if let due = task.due { body["due"] = due }
        if let area = task.area { body["area"] = area }
        if let priority = task.priority { body["priority"] = priority }
        if let estimate = task.estimate { body["estimate_min"] = estimate }
        // A task with a day or an area is clear enough to skip the inbox.
        if task.when != nil || task.due != nil || task.area != nil { body["status"] = "todo" }
        do {
            let answer = try await api.send("POST", "/api/tasks", body: ["tasks": [body], "source": "manual"])
            if answer["created"].array.isEmpty, !answer["skipped"].array.isEmpty {
                problem = "Tokia užduotis jau yra"
                return
            }
            finished = true
            Drafts.task = nil
            center.toast = TaskToast(text: "Pridėta: \(task.title)", undo: answer["undo_id"].string)
            center.changed()
            dismiss()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
        }
    }
}

/// The card of a task: everything about it, changed in place and saved with one button.
struct TaskDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    let id: Int

    @State private var loaded: JSON = .null
    @State private var areas = Resource()
    @State private var problem: String?
    @State private var busy = false

    @State private var title = ""
    @State private var status = "inbox"
    @State private var focus = false
    @State private var area = ""
    @State private var priority = 3
    @State private var hasWhen = false
    @State private var when = Date()
    @State private var hasTime = false
    @State private var hasDue = false
    @State private var due = Date()
    @State private var estimate = 0

    /// The usual lengths, and the task's own one when it is none of them.
    private static func durations(with current: Int) -> [Int] {
        let usual = [5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240]
        return current > 0 && !usual.contains(current) ? (usual + [current]).sorted() : usual
    }
    @State private var energy = ""
    @State private var repeatRule = ""
    @State private var waitingOn = ""
    @State private var notes = ""
    @State private var steps: [Step] = []
    @State private var newStep = ""
    @State private var cancelling = false
    @State private var reason = ""
    @State private var leaving = false

    private struct Step: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var done: Bool
    }

    private static let statuses = [("inbox", "Gautieji"), ("todo", "Daryti"), ("doing", "Daroma"), ("waiting", "Laukiama"), ("someday", "Kada nors")]
    private static let repeats = [("", "Nesikartoja"), ("daily", "Kasdien"), ("weekdays", "Darbo dienomis"), ("weekly", "Kas savaitę"), ("monthly", "Kas mėnesį"), ("yearly", "Kasmet")]
    private static let energies = [("", "–"), ("low", "Maža"), ("medium", "Vidutinė"), ("high", "Didelė")]

    private var closed: Bool { loaded["closed_at"].string != nil }
    private var dirty: Bool { !loaded.isNull && !closed && (!changes().isEmpty || !newStep.trimmingCharacters(in: .whitespaces).isEmpty) }

    var body: some View {
        NavigationStack {
            Form {
                if loaded.isNull {
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } else {
                    fields
                }
            }
            .navigationTitle("Užduotis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Uždaryti") {
                        if dirty { leaving = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Išsaugoti") { Task { await save() } }
                        .disabled(busy || loaded.isNull || closed || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task { await load() }
            .interactiveDismissDisabled(dirty)
            .askToDiscard($leaving, discard: { dismiss() })
            .alert("Kodėl atšaukiama?", isPresented: $cancelling) {
                TextField("Priežastis", text: $reason)
                Button("Atšaukti užduotį", role: .destructive) {
                    Task { await cancel() }
                }
                Button("Palikti", role: .cancel) {}
            }
        }
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField("Pavadinimas", text: $title, axis: .vertical).font(.headline).lineLimit(1...4).disabled(closed)
            if closed {
                LabeledContent("Būsena", value: loaded["status"].string == "cancelled" ? "Atšaukta" : "Atlikta")
            } else {
                Picker("Būsena", selection: $status) {
                    ForEach(Self.statuses, id: \.0) { Text($0.1).tag($0.0) }
                }
                if status == "waiting" { TextField("Ko laukiama?", text: $waitingOn) }
                Toggle(isOn: $focus) { Label("Svarbiausia šiandien", systemImage: "star.fill") }.tint(Theme.amber)
            }
        } footer: {
            if let problem { Text(problem).foregroundStyle(.red) }
        }
        Section("Kada") {
            Toggle("Daryti dieną", isOn: $hasWhen.animation())
            if hasWhen {
                DatePicker("Diena", selection: $when, displayedComponents: .date)
                Toggle("Laikas", isOn: $hasTime.animation())
                if hasTime { DatePicker("Laikas", selection: $when, displayedComponents: .hourAndMinute) }
            }
            Toggle("Terminas", isOn: $hasDue.animation())
            if hasDue { DatePicker("Iki", selection: $due, displayedComponents: .date) }
            Picker("Kartojimas", selection: $repeatRule) {
                ForEach(Self.repeats, id: \.0) { Text($0.1).tag($0.0) }
                if repeatRule == "after_days" { Text("Po atlikimo").tag("after_days") }
            }
        }
        .environment(\.locale, Locale(identifier: "lt_LT"))
        .disabled(closed)
        Section("Kas") {
            Picker("Sritis", selection: $area) {
                Text("Be srities").tag("")
                ForEach(AreaChoice.list(areas.json)) { Text("\($0.emoji) \($0.name)").tag($0.code) }
            }
            Picker("Prioritetas", selection: $priority) {
                Text("P1").tag(1)
                Text("P2").tag(2)
                Text("P3").tag(3)
            }
            .pickerStyle(.segmented)
            Picker("Trukmė", selection: $estimate) {
                Text("–").tag(0)
                ForEach(Self.durations(with: estimate), id: \.self) { Text(Fmt.minutes($0)).tag($0) }
            }
            LabeledContent("Sava trukmė, min") {
                TextField("–", value: Binding(get: { estimate == 0 ? nil : estimate }, set: { estimate = min(max($0 ?? 0, 0), 1440) }), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            Picker("Energija", selection: $energy) {
                ForEach(Self.energies, id: \.0) { Text($0.1).tag($0.0) }
            }
            if let project = loaded["project"].string { LabeledContent("Projektas", value: project) }
        }
        .disabled(closed)
        Section("Žingsniai") {
            ForEach($steps) { $step in
                HStack {
                    Button {
                        step.done.toggle()
                    } label: {
                        Image(systemName: step.done ? "checkmark.square.fill" : "square").foregroundStyle(step.done ? Color.green : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    TextField("Žingsnis", text: $step.text).strikethrough(step.done)
                }
            }
            .onDelete { steps.remove(atOffsets: $0) }
            .onMove { steps.move(fromOffsets: $0, toOffset: $1) }
            TextField("Naujas žingsnis", text: $newStep)
                .onSubmit(addStep)
        }
        .disabled(closed)
        Section("Pastabos") {
            TextField("Pastabos", text: $notes, axis: .vertical).lineLimit(3...12).disabled(closed)
            if let link = loaded["url"].string, let url = URL(string: link) {
                Link(destination: url) { Label(url.host() ?? link, systemImage: "link") }
            }
        }
        if !closed {
            Section {
                Button {
                    Task { await finish() }
                } label: {
                    Label("Atlikta", systemImage: "checkmark.circle.fill")
                }
                .disabled(busy)
                Button(role: .destructive) {
                    cancelling = true
                } label: {
                    Label("Atšaukti užduotį", systemImage: "xmark.circle")
                }
            }
        } else {
            Section {
                Button {
                    Task { await reopen() }
                } label: {
                    Label("Grąžinti į darbus", systemImage: "arrow.uturn.backward")
                }
                .disabled(busy)
            }
        }
    }

    private func load() async {
        guard let api = model.api else { return }
        async let list: Void = areas.load("/api/tasks/areas", model: model)
        do {
            let task = try JSON(data: try await api.get("/api/tasks/\(id)"))["task"]
            title = task["title"].string ?? ""
            status = task["status"].string ?? "inbox"
            focus = task["in_focus"].bool
            area = task["area"].string ?? ""
            priority = min(task["priority"].int ?? 3, 3)
            let day = task["when"].string.flatMap { Day.date($0) }
            hasWhen = day != nil
            when = day ?? Date()
            if let time = task["when_time"].string, let day {
                let parts = time.split(separator: ":").compactMap { Int($0) }
                if parts.count >= 2, let exact = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day) {
                    when = exact
                    hasTime = true
                }
            }
            let deadline = task["due"].string.flatMap { Day.date($0) }
            hasDue = deadline != nil
            due = deadline ?? Date()
            estimate = task["estimate_min"].int ?? 0
            energy = task["energy"].string ?? ""
            repeatRule = task["repeat"].string ?? ""
            waitingOn = task["waiting_on"].string ?? ""
            notes = task["notes"].string ?? ""
            steps = task["checklist"].array.compactMap { step in step["text"].string.map { Step(text: $0, done: step["done"].bool) } }
            loaded = task
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko atidaryti"
        }
        await list
    }

    private func addStep() {
        let text = newStep.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty && steps.count < 50 { steps.append(Step(text: text, done: false)) }
        newStep = ""
    }

    /// Only what was changed goes to the server.
    private func changes() -> [String: Any] {
        let was = loaded
        var fields: [String: Any] = [:]
        func put(_ key: String, _ now: String, _ before: String?) {
            if now != (before ?? "") { fields[key] = now.isEmpty ? NSNull() : now }
        }
        let name = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        if title != was["title"].string && !name.isEmpty { fields["title"] = name }
        if status != was["status"].string { fields["status"] = status }
        put("waiting_on", status == "waiting" ? waitingOn : (was["waiting_on"].string ?? ""), was["waiting_on"].string)
        if focus != was["in_focus"].bool { fields["focus"] = focus }
        put("area", area, was["area"].string)
        if priority != min(was["priority"].int ?? 3, 3) { fields["priority"] = priority }
        put("when", hasWhen ? Day.string(when) : "", was["when"].string)
        let clock = Calendar.current.dateComponents([.hour, .minute], from: when)
        let time = hasWhen && hasTime ? String(format: "%02d:%02d", clock.hour ?? 0, clock.minute ?? 0) : ""
        put("when_time", time, was["when_time"].string.map { String($0.prefix(5)) })
        put("due", hasDue ? Day.string(due) : "", was["due"].string)
        if estimate != (was["estimate_min"].int ?? 0) { fields["estimate_min"] = estimate == 0 ? NSNull() : estimate }
        put("energy", energy, was["energy"].string)
        put("repeat", repeatRule, was["repeat"].string)
        put("notes", notes, was["notes"].string)
        let list = steps.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        let before = was["checklist"].array.filter { $0["text"].string != nil }.map { [$0["text"].string ?? "", $0["done"].bool ? "1" : "0"] }
        if list.map({ [$0.text, $0.done ? "1" : "0"] }) != before {
            fields["checklist"] = list.map { ["text": $0.text, "done": $0.done] as [String: Any] }
        }
        return fields
    }

    private func save() async {
        if await store() { dismiss() }
    }

    /// Sends the changes; false when they did not get through.
    private func store() async -> Bool {
        addStep()
        let fields = changes()
        guard !fields.isEmpty else { return true }
        guard let api = model.api, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            let answer = try await api.send("PATCH", "/api/tasks/\(id)", body: fields)
            center.toast = TaskToast(text: "Išsaugota: \(title)", undo: answer["undo_id"].string)
            center.changed()
            return true
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
            return false
        }
    }

    /// What was typed goes first, then the tick.
    private func finish() async {
        guard let item = TaskItem(loaded), await store() else { return }
        busy = true
        defer { busy = false }
        leave(await center.complete(item, model: model))
    }

    private func reopen() async {
        guard let item = TaskItem(loaded), !busy else { return }
        busy = true
        defer { busy = false }
        leave(await center.reopen(item, model: model))
    }

    private func cancel() async {
        addStep()
        var fields = changes()
        // A closed task cannot be one of the main ones.
        if focus { fields["focus"] = nil }
        fields["status"] = "cancelled"
        fields["reason"] = reason.isEmpty ? "nebereikia" : reason
        leave(await center.patch(id, fields, text: "Užduotis atšaukta", hide: true, model: model))
    }

    /// The card closes when the change got through; otherwise it stays with what was typed and says why.
    private func leave(_ done: Bool) {
        if done {
            dismiss()
        } else {
            problem = center.problem
            center.problem = nil
        }
    }
}
