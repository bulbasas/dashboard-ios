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
    @State private var project: Int?
    @State private var projectTitle: String?
    @State private var areas = Resource()
    @State private var busy = false
    @State private var problem: String?
    @State private var leaving = false
    /// Saved or thrown away: there is no draft to keep any more.
    @State private var finished = false
    /// The day the words are counted from: "tomorrow" in an old draft means the day after it was written.
    @State private var begun = Day.today()
    @Environment(\.scenePhase) private var scene
    @FocusState private var typing: Bool

    /// The project whose page it was opened from: it has a draft of its own.
    private let home: Int?

    init(today: Bool, area: String? = nil, project: ProjectInfo? = nil) {
        home = project?.id
        _today = State(initialValue: today)
        _area = State(initialValue: area)
        _project = State(initialValue: project?.id)
        _projectTitle = State(initialValue: project?.title)
    }

    private var choices: [AreaChoice] { AreaChoice.list(areas.json) }
    private var draft: TaskDraft { TaskDraft(text: text, today: today, area: area, day: begun, project: project, projectTitle: projectTitle) }
    private var dirty: Bool { !draft.isEmpty }

    private var parsed: QuickTask {
        var task = QuickParse.parse(text, areas: choices.map(\.code), today: begun)
        if task.area == nil { task.area = area }
        if task.when == nil && task.due == nil && today { task.when = begun }
        return task
    }

    var body: some View {
        let task = parsed
        NavigationStack {
            form(task)
            .navigationTitle("Nauja užduotis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Atšaukti") {
                        if dirty { leaving = true } else { dismiss() }
                    }
                    .disabled(busy)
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
            .onChange(of: text) { _, now in
                if now.isEmpty { begun = Day.today() }
            }
            .interactiveDismissDisabled(dirty || busy)
            .askToDiscard($leaving, keep: later, discard: {
                finished = true
                stored = nil
                dismiss()
            })
            .task(id: draft) {
                try? await Task.sleep(for: .milliseconds(800))
                if !Task.isCancelled { keep() }
            }
            .onChange(of: scene) { _, now in
                if now != .active { keep() } else if text.isEmpty { begun = Day.today() }
            }
            .onDisappear(perform: keep)
        }
        .presentationDetents([.medium, .large])
    }

    private func form(_ task: QuickTask) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Ką reikia padaryti?", text: $text, axis: .vertical)
                .font(.title3)
                .lineLimit(1...4)
                .focused($typing)
                .submitLabel(.done)
            chips(task)
            if scene == .active, dirty, begun != Day.today() { counted }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Toggle(isOn: $today) { Label("Šiandien", systemImage: "sun.max") }
                        .toggleStyle(.button)
                    if project != nil, let projectTitle {
                        Toggle(isOn: Binding(get: { true }, set: { if !$0 { project = nil } })) { Label(projectTitle, systemImage: "folder") }
                            .toggleStyle(.button)
                            .accessibilityHint("Palietus nuimamas projektas")
                    }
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
        // What is typed while the task is on its way would be lost with the closing sheet.
        .disabled(busy)
        .padding(20)
    }

    /// Closes and leaves the draft for another time.
    private func later() {
        keep()
        dismiss()
    }

    private func keep() {
        if !finished { stored = dirty ? draft : nil }
    }

    private var stored: TaskDraft? {
        get {
            if let home { return Drafts.projectTasks[home] }
            return Drafts.task
        }
        nonmutating set {
            if let home { Drafts.projectTasks[home] = newValue } else { Drafts.task = newValue }
        }
    }

    /// The task that was not finished last time; an area chosen just now wins over the old one.
    private func restore() {
        guard text.isEmpty, let old = stored else { return }
        text = old.text
        today = old.today
        begun = old.day
        if area == nil { area = old.area }
        project = old.project
        projectTitle = old.projectTitle
    }

    /// Says that the days in the words are counted from the day of the draft.
    private var counted: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Juodraštis pradėtas \(begun): dienos skaičiuojamos nuo tada", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.orange)
            Button("Skaičiuoti nuo šiandien") { begun = Day.today() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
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
        if let chosen = TaskCalls.projectOfNew(project, offered: home) { body["project"] = chosen.int.map { $0 as Any } ?? NSNull() }
        if let priority = task.priority { body["priority"] = priority }
        if let estimate = task.estimate { body["estimate_min"] = estimate }
        // A task with a day, an area or a project is clear enough to skip the inbox.
        if task.when != nil || task.due != nil || task.area != nil || project != nil { body["status"] = "todo" }
        do {
            let answer = try await api.send("POST", "/api/tasks", body: ["tasks": [body], "source": "manual"])
            if answer["created"].array.isEmpty, !answer["skipped"].array.isEmpty {
                problem = "Tokia užduotis jau yra"
                return
            }
            finished = true
            stored = nil
            dismiss()
            center.say("Pridėta: \(task.title)", undo: answer["undo_id"].string)
            center.changed()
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
    @State private var projects = Resource()
    @State private var problem: String?
    @State private var busy = false

    @State private var title = ""
    @State private var status = "inbox"
    @State private var focus = false
    @State private var area = ""
    /// 0: in no project.
    @State private var project = 0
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
    /// Saved or thrown away: there is no draft to keep any more.
    @State private var finished = false
    /// Changes that were typed over another version of the task: the person says whether to use them.
    @State private var older: TaskEdit?
    @Environment(\.scenePhase) private var scene

    private struct Step: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var done: Bool
    }

    /// The statuses such a task may have, and always the one it has.
    private var statuses: [(String, String)] {
        let own = loaded["status"].string
        let columns = BoardColumn.of(isClaude ? .claude : .me, center.features)
        return BoardColumn.allCases.filter { $0 != .done && (columns.contains($0) || $0.rawValue == own) }
            .map { ($0.rawValue, $0 == .someday && !isClaude ? "Kada nors" : $0.title) }
    }
    private static let repeats = [("", "Nesikartoja"), ("daily", "Kasdien"), ("weekdays", "Darbo dienomis"), ("weekly", "Kas savaitę"), ("monthly", "Kas mėnesį"), ("yearly", "Kasmet")]
    private static let energies = [("", "–"), ("low", "Maža"), ("medium", "Vidutinė"), ("high", "Didelė")]

    private var isClaude: Bool { loaded["queue"].string == "claude" }
    private var closed: Bool { loaded["closed_at"].string != nil }
    private var dirty: Bool { edit != nil }

    /// What was changed and not sent yet, as it waits on the disk.
    private var edit: TaskEdit? {
        guard !loaded.isNull, !closed else { return nil }
        let fields = changes()
        guard !fields.isEmpty, let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return nil }
        return TaskEdit(id: id, stamp: loaded["updated_at"].string, changes: data)
    }

    var body: some View {
        NavigationStack {
            card
                .alert("Yra neišsaugotų pakeitimų", isPresented: Binding(get: { older != nil }, set: { _ in })) {
                    Button("Naudoti juodraštį") {
                        if let older { restore(older) }
                        older = nil
                    }
                    Button("Išmesti juodraštį", role: .destructive) {
                        older = nil
                        forget()
                    }
                } message: {
                    Text("Nuo to laiko užduotis pakeista kitur. Juodraštyje likę laukai pakeis naujesnius, kai išsaugosi.")
                }
        }
        .interactiveDismissDisabled(dirty || busy)
        .task(id: edit) {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { keep() }
        }
        .onChange(of: scene) { _, now in
            if now != .active { keep() }
        }
        .onDisappear(perform: keep)
    }

    private var card: some View {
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
        .disabled(busy)
        .navigationTitle(isClaude ? loaded["board_id"].string ?? "Claude" : "Užduotis")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Uždaryti") {
                    if dirty { leaving = true } else { dismiss() }
                }
                .disabled(busy)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Išsaugoti") { Task { await save() } }
                    .disabled(busy || loaded.isNull || closed || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .task { await load() }
        .askToDiscard($leaving, keep: later, discard: {
            finished = true
            forget()
            dismiss()
        })
        .alert("Kodėl atšaukiama?", isPresented: $cancelling) {
            TextField("Priežastis", text: $reason)
            Button("Atšaukti užduotį", role: .destructive) {
                Task { await cancel() }
            }
            Button("Palikti", role: .cancel) {}
        }
    }

    /// Closes and leaves the changes for another time.
    private func later() {
        keep()
        dismiss()
    }

    private func keep() {
        let edit = edit
        switch DraftStep.next(opened: !loaded.isNull && !closed && older == nil, finished: finished, changed: edit != nil) {
        case .keep:
            if let edit { Drafts.edits = Drafts.edits.filter { $0.id != id } + [edit] }
        case .drop:
            forget()
        case .wait:
            break
        }
    }

    private func forget() {
        let all = Drafts.edits
        if all.contains(where: { $0.id == id }) { Drafts.edits = all.filter { $0.id != id } }
    }

    /// Puts the changes of the draft over the task; `loaded` stays what the server has.
    private func restore(_ old: TaskEdit) {
        show(loaded.merging(Self.shown(old.changes)))
    }

    /// The fields of a change under the names a task has them.
    private static func shown(_ changes: Data) -> JSON {
        guard var fields = (try? JSON(data: changes))?.object else { return .null }
        if let focus = fields["focus"] { fields["in_focus"] = focus }
        // The change names the project by its number, the task has the number elsewhere and the name here.
        if let project = fields.removeValue(forKey: "project") {
            fields["project_id"] = project
            fields["project"] = JSON.null
        }
        return .object(fields)
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField("Pavadinimas", text: $title, axis: .vertical).font(.headline).lineLimit(1...4).disabled(closed)
            if closed {
                LabeledContent("Būsena", value: loaded["status"].string == "cancelled" ? "Atšaukta" : "Atlikta")
            } else {
                Picker("Būsena", selection: $status) {
                    ForEach(statuses, id: \.0) { Text($0.1).tag($0.0) }
                }
                if status == "waiting" { TextField("Ko laukiama?", text: $waitingOn) }
                if !isClaude { Toggle(isOn: $focus) { Label("Svarbiausia šiandien", systemImage: "star.fill") }.tint(Theme.amber) }
            }
        } footer: {
            if let problem { Text(problem).foregroundStyle(.red) }
        }
        if isClaude { claude }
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
                if isClaude { Text("P4").tag(4) }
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
            Picker("Projektas", selection: $project) {
                Text("Be projekto").tag(0)
                ForEach(projectChoices) { Text($0.title).tag($0.id) }
            }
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

    /// The open projects and the one the task is in.
    private var projectChoices: [ProjectOption] {
        let own = loaded["project_id"].int
        var list = ProjectInfo.choices(ProjectInfo.list(projects.json), own: own, picked: project).map { ProjectOption(id: $0.id, title: $0.title) }
        for id in [own, project == 0 ? nil : project].compactMap({ $0 }) where !list.contains(where: { $0.id == id }) {
            list.append(ProjectOption(id: id, title: id == own ? loaded["project"].string ?? "Projektas #\(id)" : "Projektas #\(id)"))
        }
        return list
    }

    private struct ProjectOption: Identifiable {
        let id: Int
        let title: String
    }

    /// What only a task of Claude has: where it is done, by which session, what came out.
    @ViewBuilder private var claude: some View {
        let card = BoardCard(loaded)
        Section("Claude Code") {
            if card?.waitsOwner == true {
                Label("Laukia tavęs", systemImage: "person.fill.questionmark").foregroundStyle(.orange)
            }
            if let folder = loaded["folder"].string { LabeledContent("Aplankas", value: folder).textSelection(.enabled) }
            if let url = card?.session {
                Link(destination: url) { Label("Atidaryti sesiją\(card?.sessionName.map { " \($0)" } ?? "")", systemImage: "arrow.up.right.square") }
            } else if let name = card?.sessionName {
                LabeledContent("Sesija", value: name)
            }
            if let result = card?.result {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Rezultatas").font(.footnote).foregroundStyle(.secondary)
                    Text(result).textSelection(.enabled)
                }
            }
        }
    }

    private func load() async {
        guard let api = model.api else { return }
        async let known: Void = projects.load(TaskCalls.projects, model: model)
        async let list: Void = areas.load("/api/tasks/areas", model: model)
        async let board: Void = center.probe(model: model)
        do {
            let task = try JSON(data: try await api.get("/api/tasks/\(id)"))["task"]
            show(task)
            loaded = task
            if !closed, let old = Drafts.edits.first(where: { $0.id == id }) {
                // Over another version of the task the changes come back only when the person says so.
                if old.stamp == task["updated_at"].string { restore(old) } else { older = old }
            }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko atidaryti"
        }
        _ = await (list, known, board)
    }

    /// The fields with the version they are a change of; an older server does not take that word.
    private func guarded(_ fields: [String: Any]) -> [String: Any] {
        guard center.features.projects, let stamp = loaded["updated_at"].string else { return fields }
        return fields.merging(["expect": ["updated_at": stamp]]) { now, _ in now }
    }

    /// The task was changed elsewhere: shows it as it is now, with what was typed here still over it.
    private func rebase() async {
        guard let api = model.api, let mine = try? JSONSerialization.data(withJSONObject: changes()),
              let task = try? JSON(data: try await api.get("/api/tasks/\(id)"))["task"], !task.isNull else { return }
        show(task.merging(Self.shown(mine)))
        loaded = task
        problem = closed ? "Užduotis tuo metu buvo uždaryta kitur" : "Užduotis tuo metu buvo pakeista kitur. Tavo pakeitimai liko: išsaugojus jie pakeis naujesnius laukus"
    }

    /// Fills the form.
    private func show(_ task: JSON) {
        title = task["title"].string ?? ""
        status = task["status"].string ?? "inbox"
        focus = task["in_focus"].bool
        area = task["area"].string ?? ""
        project = task["project_id"].int ?? 0
        priority = task["priority"].int ?? 3
        let day = task["when"].string.flatMap { Day.date($0) }
        hasWhen = day != nil
        when = day ?? Date()
        hasTime = false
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
        if let change = TaskCalls.projectChange(from: was["project_id"].int, to: project == 0 ? nil : project) { fields["project"] = change.int.map { $0 as Any } ?? NSNull() }
        if priority != (was["priority"].int ?? 3) { fields["priority"] = priority }
        put("when", hasWhen ? Day.string(when) : "", was["when"].string)
        let clock = Calendar.current.dateComponents([.hour, .minute], from: when)
        let time = hasWhen && hasTime ? String(format: "%02d:%02d", clock.hour ?? 0, clock.minute ?? 0) : ""
        put("when_time", time, was["when_time"].string.map { String($0.prefix(5)) })
        put("due", hasDue ? Day.string(due) : "", was["due"].string)
        if estimate != (was["estimate_min"].int ?? 0) { fields["estimate_min"] = estimate == 0 ? NSNull() : estimate }
        put("energy", energy, was["energy"].string)
        put("repeat", repeatRule, was["repeat"].string)
        put("notes", notes, was["notes"].string)
        // A step that was typed and not added yet counts too.
        let list = (steps + [Step(text: newStep.trimmingCharacters(in: .whitespaces), done: false)])
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .prefix(50)
        let before = was["checklist"].array.filter { $0["text"].string != nil }.map { [$0["text"].string ?? "", $0["done"].bool ? "1" : "0"] }
        if list.map({ [$0.text, $0.done ? "1" : "0"] }) != before {
            fields["checklist"] = list.map { ["text": $0.text, "done": $0.done] as [String: Any] }
        }
        return fields
    }

    private func save() async {
        guard !busy, await store() else { return }
        finished = true
        forget()
        dismiss()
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
            let answer = try await api.send("PATCH", "/api/tasks/\(id)", body: guarded(fields))
            // The card may stay open when the tick after this fails: what went through is no change any more.
            if let sent = try? JSONSerialization.data(withJSONObject: fields) { loaded = loaded.merging(Self.shown(sent)) }
            if let stamp = answer["item"]["updated_at"].string { loaded = loaded.merging(.object(["updated_at": .string(stamp)])) }
            center.say("Išsaugota: \(title)", undo: answer["undo_id"].string)
            center.changed()
            return true
        } catch APIError.refused(let refusal) where refusal.code == "stale" {
            problem = refusal.text
            await rebase()
            return false
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
            return false
        }
    }

    /// What was typed goes first, then the tick.
    private func finish() async {
        guard !busy, let item = TaskItem(loaded), await store() else { return }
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
        guard !busy else { return }
        busy = true
        defer { busy = false }
        addStep()
        var fields = changes()
        // A closed task cannot be one of the main ones.
        if focus { fields["focus"] = nil }
        fields["status"] = "cancelled"
        fields["reason"] = reason.isEmpty ? "nebereikia" : reason
        let body = guarded(fields)
        var stale = false
        leave(await center.run("Užduotis atšaukta", hide: id, model: model) { api in
            do {
                return try await api.send("PATCH", "/api/tasks/\(id)", body: body)
            } catch APIError.refused(let refusal) where refusal.code == "stale" {
                stale = true
                throw APIError.refused(refusal)
            }
        })
        if stale { await rebase() }
    }

    /// The card closes when the change got through; otherwise it stays with what was typed and says why.
    private func leave(_ done: Bool) {
        if done {
            finished = true
            forget()
            dismiss()
        } else {
            problem = center.problem
            center.problem = nil
        }
    }
}
