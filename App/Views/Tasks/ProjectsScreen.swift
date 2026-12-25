import DashKit
import SwiftUI

/// All the projects by how far they are.
struct ProjectsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    @State private var answer = Resource()
    @State private var adding = false

    var body: some View {
        let projects = ProjectInfo.list(answer.json)
        let closed = projects.filter(\.status.isClosed)
        List {
            if !answer.unsupported, answer.problem != nil || (answer.json.isNull && answer.loading) {
                Freshness(resource: answer).listRowBackground(Color.clear)
            }
            let programs = projects.filter { $0.kind == .program && !$0.status.isClosed }
            if !programs.isEmpty {
                Section("Programos") {
                    ForEach(programs) { row($0) }
                }
            }
            ForEach(ProjectStatus.allCases.filter { !$0.isClosed }, id: \.self) { status in
                let list = projects.filter { $0.status == status && $0.kind != .program }
                if !list.isEmpty {
                    Section(status.group) {
                        ForEach(list) { row($0) }
                    }
                }
            }
            if !closed.isEmpty {
                Section {
                    DisclosureGroup("Baigti ir atšaukti: \(closed.count)") {
                        ForEach(closed) { row($0) }
                    }
                }
            }
        }
        .overlay {
            if answer.unsupported {
                ContentUnavailableView("Šis serveris projektų dar nepalaiko", systemImage: "folder", description: Text("Projektai atsiras, kai serveris bus atnaujintas."))
            } else if projects.isEmpty && !answer.json.isNull {
                ContentUnavailableView {
                    Label("Projektų dar nėra", systemImage: "folder")
                } description: {
                    Text("Projektas sujungia užduotis, kurios veda į vieną rezultatą.")
                } actions: {
                    Button("Naujas projektas") { adding = true }.buttonStyle(.glass)
                }
            }
        }
        .page()
        .navigationTitle("Projektai")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Naujas projektas", systemImage: "folder.badge.plus") { adding = true }.disabled(answer.unsupported)
            }
        }
        .refreshable { await load() }
        .task(id: center.version) { await load() }
        .sheet(isPresented: $adding) {
            ProjectEditor(project: nil, kinds: center.features.projects || projects.contains { $0.kind != nil }, known: Set(projects.map(\.id))).environment(center)
        }
    }

    private func row(_ project: ProjectInfo) -> some View {
        NavigationLink {
            ProjectPage(id: project.id, title: project.title)
        } label: {
            ProjectRow(project: project)
        }
    }

    private func load() async {
        async let board: Void = center.probe(model: model)
        await answer.load(TaskCalls.projects, model: model)
        await board
    }
}

/// A project in a list: how much of it is done and what comes next.
struct ProjectRow: View {
    let project: ProjectInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(project.title)
            let about = [project.kind == .program && project.status != .active ? project.status.title : nil, project.areaName.map { [project.areaEmoji, $0].compactMap { $0 }.joined(separator: " ") }, project.due.map { "iki \(TaskItem.short($0))" }]
                .compactMap { $0 }.joined(separator: " · ")
            if !about.isEmpty { Text(about).font(.footnote).foregroundStyle(.secondary) }
            if project.total > 0 {
                ProgressView(value: Double(project.done), total: Double(project.total)) {
                    Text("\(project.done) iš \(project.total)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if project.waitsOwner > 0 {
                Label("Laukia tavęs: \(project.waitsOwner)", systemImage: "person.fill.questionmark").font(.footnote).foregroundStyle(.orange)
            }
            if !project.status.isClosed {
                if let next = project.nextStep {
                    Text("Toliau: \(next)").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                } else if project.status == .active && project.kind != .program {
                    Text("Nėra kito žingsnio").font(.footnote).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A project: what it is for and its tasks, the owner's and the ones of Claude.
struct ProjectPage: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    let id: Int
    let title: String
    @State private var answer = Resource()
    @State private var editing = false
    @State private var linking = false
    @State private var detaching = false
    @State private var adding = false

    var body: some View {
        let project = ProjectInfo(answer.json["project"])
        let tasks = answer.json["steps"].array.compactMap(TaskItem.init).filter { !center.hides($0.id) }
        let open = tasks.filter { !BoardColumn(status: $0.status).isDone }
        let closed = tasks.filter { BoardColumn(status: $0.status).isDone }
        List {
            if answer.problem != nil || (answer.json.isNull && answer.loading) {
                Freshness(resource: answer).listRowBackground(Color.clear)
            }
            if let project {
                Section {
                    // As the server counts: the cancelled ones are no progress.
                    if project.total > 0 {
                        ProgressView(value: Double(project.done), total: Double(project.total)) {
                            Text("\(project.done) iš \(project.total) užduočių")
                        }
                    }
                    if let kind = project.kind { LabeledContent("Rūšis", value: kind.title) }
                    LabeledContent("Būsena", value: project.status.title)
                    if let area = project.areaName { LabeledContent("Sritis", value: [project.areaEmoji, area].compactMap { $0 }.joined(separator: " ")) }
                    if let due = project.due { LabeledContent("Terminas", value: due) }
                    if let outcome = project.outcome { words("Rezultatas", outcome) }
                    if let why = project.why { words("Kodėl", why) }
                    if let notes = project.notes { words("Pastabos", notes) }
                    if !project.aliases.isEmpty { words("Claude aplankai ir vardai", project.aliases.joined(separator: "\n")) }
                    NavigationLink {
                        ProjectBoard(id: id, title: project.title)
                    } label: {
                        Label("Lenta", systemImage: "rectangle.split.3x1")
                    }
                }
                Section("Užduotys") {
                    ForEach(open) { row($0, closed: false) }
                    // A closed project takes no tasks until it is opened again.
                    if !project.status.isClosed {
                        Button("Nauja užduotis", systemImage: "plus") { adding = true }
                        Button("Pririšti esamas", systemImage: "link") { linking = true }
                    }
                    if tasks.count > 1 { Button("Atrišti kelias", systemImage: "folder.badge.minus") { detaching = true } }
                }
                if !closed.isEmpty {
                    Section {
                        DisclosureGroup("Atlikta ir atšaukta: \(closed.count)") {
                            ForEach(closed) { row($0, closed: true) }
                        }
                    }
                }
            }
        }
        .page()
        .navigationTitle(project?.title ?? title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Keisti", systemImage: "square.and.pencil") { editing = true }.disabled(project == nil)
            }
        }
        .refreshable { await load() }
        .task(id: center.version) { await load() }
        .sheet(isPresented: $editing) {
            if let project { ProjectEditor(project: project, kinds: project.kind != nil).environment(center) }
        }
        .sheet(isPresented: $linking) {
            LinkTasksSheet(project: id, detaches: false).environment(center)
        }
        .sheet(isPresented: $detaching) {
            LinkTasksSheet(project: id, detaches: true).environment(center)
        }
        .sheet(isPresented: $adding) {
            QuickAddSheet(today: false, project: project).environment(center)
        }
    }

    private func words(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.footnote).foregroundStyle(.secondary)
            Text(text).textSelection(.enabled)
        }
    }

    private func row(_ item: TaskItem, closed: Bool) -> some View {
        TaskRow(item: item, showArea: false, closed: closed, detach: {
            Task {
                let result = await center.link([item.id], to: nil, text: "Atrišta: \(item.title)", hide: true, model: model)
                if let problem = result.problem { center.problem = problem }
            }
        })
    }

    private func load() async {
        await center.refresh([answer]) {
            await answer.load(TaskCalls.project(id), model: model)
        }
    }
}

private extension BoardColumn {
    var isDone: Bool { self == .done }
}

/// Tasks to put into a project or to take out of it, several at once: the open ones of both queues, or the ones it has.
private struct LinkTasksSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    let project: Int
    let detaches: Bool
    @State private var answer = Resource()
    @State private var chosen: Set<Int> = []
    @State private var words = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        let all = answer.json[detaches ? "steps" : "items"].array.compactMap { BoardCard($0, byFolder: true) }.filter { detaches || $0.project != project }
        let found = all.filter { card in
            words.isEmpty || [card.title, card.number, card.projectName].contains { $0?.localizedStandardContains(words) == true }
        }
        NavigationStack {
            List {
                if let problem { Text(problem).foregroundStyle(.red) }
                if answer.problem != nil || (answer.json.isNull && answer.loading) {
                    Freshness(resource: answer).listRowBackground(Color.clear)
                }
                ForEach(found) { card in
                    Button {
                        if chosen.remove(card.id) == nil { chosen.insert(card.id) }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: chosen.contains(card.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(chosen.contains(card.id) ? Theme.accent : .secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(card.title).foregroundStyle(Color.primary)
                                let about = [card.number, card.isCancelled ? "Atšaukta" : card.column.title, detaches ? nil : card.projectName].compactMap { $0 }.joined(separator: " · ")
                                Text(about).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen.contains(card.id) ? .isSelected : [])
                }
            }
            .overlay {
                if found.isEmpty && !answer.json.isNull {
                    ContentUnavailableView(words.isEmpty ? (detaches ? "Nėra ko atrišti" : "Nėra ko pririšti") : "Nieko nerasta", systemImage: "link")
                }
            }
            .disabled(busy)
            .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "Ieškoti")
            .navigationTitle(chosen.isEmpty ? (detaches ? "Atrišti užduotis" : "Pririšti užduotis") : "Pasirinkta: \(chosen.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Atšaukti") { dismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(detaches ? "Atrišti" : "Pririšti") { Task { await link() } }.disabled(busy || chosen.isEmpty)
                }
            }
            .task { await load() }
        }
        .interactiveDismissDisabled(busy)
    }

    private func load() async {
        if detaches {
            await answer.load(TaskCalls.project(project), model: model)
        } else {
            await answer.load(TaskCalls.open(.all), pages: true, model: model)
        }
    }

    private func link() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let result = await center.link(chosen.sorted(), to: detaches ? nil : project, text: "\(detaches ? "Atrišta" : "Pririšta"): \(chosen.count)", model: model)
        chosen.subtract(result.linked)
        if chosen.isEmpty {
            dismiss()
        } else {
            // What got through is in the project already; the rest stays ticked for another try.
            problem = result.problem
            await load()
        }
    }
}

/// A new project, or the changes of a saved one.
struct ProjectEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    private let id: Int?
    private let kinds: Bool
    /// The projects there were when a new one was begun.
    private let known: Set<Int>
    /// As the form was opened: a list that comes meanwhile does not change what counts as typed.
    @State private var before: ProjectForm
    @State private var form: ProjectForm
    /// Saved or thrown away: there is no draft to keep any more.
    @State private var finished = false
    @State private var opened = false
    /// Sent and without a clear answer: it may be there already. A new project lies on the disk before the request goes out.
    @State private var sent: ProjectSent?
    /// The key of the new project, the same for all its tries.
    @State private var key: String?
    @State private var twin: ProjectInfo?
    @State private var areas = Resource()
    @State private var busy = false
    @State private var problem: String?
    @State private var leaving = false
    /// Too many active projects: one of these has to give way.
    @State private var crowded: Refusal?

    init(project: ProjectInfo?, kinds: Bool, known: Set<Int> = []) {
        let form = project.map { ProjectForm($0) } ?? ProjectForm(kinds: kinds)
        id = project?.id
        self.kinds = kinds
        self.known = known
        _before = State(initialValue: form)
        _form = State(initialValue: form)
    }

    private var statuses: [ProjectStatus] { id == nil ? ProjectForm.beginnings : ProjectForm.choices(from: before.status) }
    private var dirty: Bool { form != before }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Kas bus padaryta?", text: $form.title, axis: .vertical).font(.headline).lineLimit(1...4)
                    if form.kind != nil {
                        Picker("Rūšis", selection: Binding(get: { form.kind }, set: { choose($0) })) {
                            ForEach(ProjectKind.allCases, id: \.self) { Text($0.title).tag(ProjectKind?.some($0)) }
                        }
                        .pickerStyle(.segmented)
                    }
                    Picker("Būsena", selection: $form.status) {
                        ForEach(statuses, id: \.self) { Text($0.title).tag($0) }
                    }
                    if form.status.isClosed && form.status != before.status {
                        TextField(form.status == .cancelled ? "Kodėl atšaukiamas?" : "Kaip baigėsi? (nebūtina)", text: $form.reason, axis: .vertical).lineLimit(1...4)
                    }
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else if let kind = form.kind {
                        Text(kind == .goal ? "Turi pabaigą ir užima vietą tarp aktyvių." : "Tęsiasi nuolat, aktyvių vietos neužima.")
                    }
                }
                Section {
                    Picker("Sritis", selection: $form.area) {
                        Text("Be srities").tag("")
                        ForEach(areaChoices) { Text("\($0.emoji) \($0.name)").tag($0.code) }
                    }
                    Picker("Prioritetas", selection: $form.priority) {
                        ForEach(1...3, id: \.self) { Text("P\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Terminas", isOn: Binding(get: { form.due != nil }, set: { form.due = $0 ? before.due ?? Day.today() : nil }).animation())
                    if form.due != nil {
                        DatePicker("Iki", selection: Binding(get: { form.due.flatMap { Day.date($0) } ?? Date() }, set: { form.due = Day.string($0) }), displayedComponents: .date)
                            .environment(\.locale, Locale(identifier: "lt_LT"))
                    }
                }
                Section("Rezultatas") {
                    TextField("Iš ko matysis, kad padaryta", text: $form.outcome, axis: .vertical).lineLimit(2...8)
                }
                Section("Kodėl") {
                    TextField("Kam to reikia", text: $form.why, axis: .vertical).lineLimit(2...8)
                }
                Section("Pastabos") {
                    TextField("Pastabos", text: $form.notes, axis: .vertical).lineLimit(3...12)
                }
                if form.kind != nil {
                    Section {
                        TextField("Po vieną eilutėje", text: $form.aliases, axis: .vertical)
                            .lineLimit(2...8)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    } header: {
                        Text("Claude aplankai ir vardai")
                    } footer: {
                        Text("Claude užduotys iš šių aplankų į projektą patenka pačios.")
                    }
                }
            }
            .disabled(busy)
            .navigationTitle(id == nil ? "Naujas projektas" : "Projektas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Atšaukti") {
                        if dirty || sent != nil { leaving = true } else { dismiss() }
                    }
                    .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Išsaugoti") { Task { await save() } }.disabled(busy || form.title.isEmpty)
                }
            }
            .task { await areas.load("/api/tasks/areas", model: model) }
            .task {
                restore()
                guard let sent, let api = model.api else { return }
                if sent.made != nil {
                    problem = "Paskutiniai pakeitimai gal neišsaugoti. Išsaugok dar kartą"
                } else if sent.hasKey {
                    problem = Self.lost
                } else if !busy {
                    busy = true
                    await look(api)
                    busy = false
                }
            }
            .askToDiscard($leaving, keep: later, discard: { discard() })
            .confirmationDialog("Toks projektas jau sukurtas", isPresented: Binding(get: { twin != nil }, set: { if !$0 { twin = nil } }), titleVisibility: .visible, presenting: twin) { project in
                Button("Palikti sukurtą") { discard() }
                Button("Įrašyti pakeitimus į sukurtą") {
                    if sent == nil { sent = ProjectSent() }
                    sent?.made = project.id
                    Task { await save() }
                }
                Button("Kurti dar vieną") {
                    sent = nil
                    key = nil
                    Task { await save() }
                }
                Button("Atšaukti", role: .cancel) {}
            } message: { project in
                Text("„\(project.title)“ (#\(project.id)). Ankstesnis bandymas pavyko, tik atsakymas nepasiekė telefono. Ką parašei po jo, sukurtame projekte nėra.")
            }
            .confirmationDialog("Kurį pristabdyti?", isPresented: Binding(get: { crowded != nil }, set: { if !$0 { crowded = nil } }), titleVisibility: .visible, presenting: crowded) { refusal in
                ForEach(refusal.choices.filter { $0.id != id && $0.id != sent?.made }) { choice in
                    Button(choice.title) { Task { await save(pausing: choice.id) } }
                }
                Button("Atšaukti", role: .cancel) {}
            } message: { refusal in
                Text(refusal.text)
            }
        }
        .interactiveDismissDisabled(dirty || busy)
        .task(id: form) {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { keep() }
        }
        .onChange(of: scene) { _, now in
            if now != .active { keep() }
        }
        .onDisappear { keep() }
    }

    /// A new program is under way from the start, a new goal begins as a plan.
    private func choose(_ kind: ProjectKind?) {
        form.kind = kind
        guard id == nil else { return }
        if kind == .program && form.status == .plan { form.status = .active }
        if kind == .goal && form.status == .active { form.status = .plan }
    }

    /// What was not sent last time, over the project as it is now.
    private func restore() {
        guard !opened else { return }
        opened = true
        guard let old = Drafts.projects.first(where: { $0.id == id }) else { return }
        form = old.form.rebased(from: old.before, onto: before)
        sent = old.sent
        if id == nil {
            key = old.key
            // Whether the server knows the kinds may not be clear yet: what was chosen stays until it is.
            form.kind = old.form.kind ?? form.kind
        } else if !kinds {
            form.kind = nil
        }
    }

    /// Reads the projects again: did the one without an answer get there? Nothing is sent from here.
    /// True: the list came and does not have it.
    @discardableResult
    private func look(_ api: API) async -> Bool {
        guard let was = sent else { return true }
        var absent = false
        do {
            let list = ProjectInfo.list(try await api.run(TaskCalls.projects))
            guard model.api === api else { return false }
            if let same = was.twin(in: list) {
                twin = same
            } else {
                absent = true
                sent?.looked = true
                sent?.known.formUnion(list.map(\.id))
                problem = "Atsakymo nebuvo, bet sąraše tokio projekto nėra. Jei reikia, išsaugok dar kartą"
            }
        } catch APIError.unauthorized {
            if model.api === api { model.expire() }
            return false
        } catch {
            problem = "Neaišku, ar projektas sukurtas. Išsaugant pirma bus patikrintas sąrašas. \(TaskCenter.words(error))"
        }
        keep()
        return absent
    }

    /// False: it is not on the disk.
    @discardableResult
    private func keep() -> Bool {
        let others = Drafts.projects.filter { $0.id != id }
        switch DraftStep.next(opened: opened, finished: finished, changed: dirty || sent != nil) {
        case .keep: return Drafts.keep(others + [ProjectDraft(id: id, before: before, form: form, sent: sent, key: key)])
        case .drop: return Drafts.keep(others)
        case .wait: return true
        }
    }

    private func forget() {
        finished = true
        Drafts.projects = Drafts.projects.filter { $0.id != id }
    }

    /// Closes and leaves the form for another time.
    private func later() {
        keep()
        dismiss()
    }

    private func discard() {
        forget()
        if twin != nil || sent != nil { center.changed() }
        dismiss()
    }

    /// The areas, and the one the project has when it is not among them.
    private var areaChoices: [AreaChoice] {
        let list = AreaChoice.list(areas.json)
        if form.area.isEmpty || list.contains(where: { $0.code == form.area }) { return list }
        return list + [AreaChoice(code: form.area, name: form.area, emoji: "•")]
    }

    private static let lost = "Atsakymo nebuvo, projektas gal jau sukurtas. Išsaugok dar kartą: antro tokio nebus"

    private func save(pausing: Int? = nil) async {
        guard let api = model.api, !busy else { return }
        if let missing = form.problem(from: id == nil ? nil : before) {
            problem = missing
            return
        }
        busy = true
        defer { busy = false }
        if let made = sent?.made {
            await resume(made, api, pausing)
        } else if let id {
            await change(id, api, pausing)
        } else {
            await create(api, pausing)
        }
    }

    // An answer that comes after the sign-in expired belongs to nobody: the draft on the disk may be a newer one by then.

    private func change(_ id: Int, _ api: API, _ pausing: Int?) async {
        var fields = form.changes(from: before)
        if fields.object.isEmpty {
            forget()
            dismiss()
            return
        }
        if let pausing { fields = fields.merging(.object(["pause_id": .number(Double(pausing))])) }
        // An expired sign-in closes everything: what was typed is on the disk by then.
        keep()
        do {
            let answer = try await api.run(TaskCalls.changeProject(id, fields))
            guard model.api === api else { return }
            finish(answer, undo: [answer["undo_id"].string])
        } catch APIError.unauthorized {
            if model.api === api { model.expire() }
        } catch {
            guard model.api === api else { return }
            problem = TaskCenter.words(error)
            if !Self.isRefusal(error) {
                // It may have got through: the next save looks at the project as it is.
                sent = ProjectSent(forms: [before, form], made: id)
                keep()
            }
            offer(error)
        }
    }

    /// A new project. A try without an answer is on the disk, and nothing goes out again unless the person says so.
    private func create(_ api: API, _ pausing: Int?) async {
        let features: ServerFeatures
        var form = form
        var known = known
        let fields: JSON
        var again = false
        let before = sent
        let key = self.key ?? UUID().uuidString.lowercased()
        self.key = key
        do {
            _ = try await center.ask(api)
            guard model.api === api else { return }
            if form.kind != nil {
                guard let has = await center.hasBoard(api) else {
                    problem = "Nepavyko patikrinti serverio. Niekas neišsiųsta, bandyk dar kartą"
                    return
                }
                if !has && !kinds { form.kind = nil }
            }
            features = center.features
            switch ProjectStep.next(form, sent: before, key: key, pausing: pausing, features) {
            case .change(let made):
                await resume(made, api, pausing)
                return
            case .send(let new):
                fields = new
                // Without a key only the list tells later what is new in it: it has to be of this moment.
                if !features.projectKey { known = Set(ProjectInfo.list(try await api.run(TaskCalls.projects)).map(\.id)) }
            case .again(let same):
                fields = same
                again = true
            case .look:
                // Before a repeat the list is read anew, and the first time only read.
                guard await look(api), before?.looked == true else { return }
                fields = ProjectStep.fields(form, key: key, pausing: pausing, features)
            }
        } catch APIError.unauthorized {
            if model.api === api { model.expire() }
            return
        } catch {
            // Nothing was sent.
            problem = TaskCenter.words(error)
            return
        }
        guard model.api === api else { return }
        problem = nil
        if !again { sent = ProjectSent.trying(fields, form, known: known, after: sent) }
        // The app may be stopped before the answer: what is sent has to be on the disk by then.
        guard keep() else {
            sent = before
            problem = "Telefone nepavyko įrašyti juodraščio, todėl niekas neišsiųsta. Gal trūksta vietos"
            return
        }
        do {
            let answer = try await api.run(TaskCalls.addProject(fields))
            guard model.api === api else { return }
            guard let project = ProjectInfo(answer["project"]), again || before != nil else {
                finish(answer, undo: [answer["undo_id"].string])
                return
            }
            sent?.made = project.id
            await catchUp(project, api, pausing, undo: answer["undo_id"].string)
        } catch APIError.unauthorized {
            guard model.api === api else { return }
            if !again { sent = before }
            keep()
            model.expire()
        } catch APIError.refused(let refusal) where refusal.status < 500 {
            guard model.api === api else { return }
            problem = refusal.text
            // What the person has in the form now is not what this answer is about.
            let other = again && before?.forms.last != form
            sent = ProjectSent.left(refusal, before: before)
            if refusal.used == .undone { self.key = nil }
            if case .changed(let project) = refusal.used { twin = project }
            keep()
            if refusal.code.hasPrefix("limit_") {
                if other { await create(api, nil) } else if features.projectPause { offer(APIError.refused(refusal)) }
            }
        } catch {
            guard model.api === api else { return }
            keep()
            if sent?.hasKey == true { problem = "\(TaskCenter.words(error)). \(Self.lost)" } else { await look(api) }
        }
    }

    /// The project is there, and what was typed since may not be: compares with it as it is now.
    private func resume(_ made: Int, _ api: API, _ pausing: Int?) async {
        do {
            let answer = try await api.run(TaskCalls.project(made))
            guard model.api === api else { return }
            guard let project = ProjectInfo(answer["project"]) else { throw APIError.badAnswer }
            await catchUp(project, api, pausing, undo: nil)
        } catch APIError.unauthorized {
            if model.api === api { model.expire() }
        } catch {
            guard model.api === api else { return }
            problem = TaskCenter.words(error)
            if id == nil, case APIError.refused(let refusal) = error, refusal.code == "not_found" {
                // Taken back meanwhile: another one is made only when the person saves again.
                sent = nil
                key = nil
                problem = "Sukurto projekto nebėra. Jei jo vis dar reikia, išsaugok dar kartą: bus sukurtas naujas"
                keep()
            }
        }
    }

    private func catchUp(_ project: ProjectInfo, _ api: API, _ pausing: Int?, undo: String?) async {
        var changes = (sent ?? ProjectSent()).changes(to: form, over: ProjectForm(project))
        if changes.object.isEmpty {
            finish(.null, undo: [undo])
            return
        }
        if let pausing, changes["status"].string == ProjectStatus.active.rawValue { changes = changes.merging(.object(["pause_id": .number(Double(pausing))])) }
        // Its number and this try stay with the draft until an answer comes.
        sent?.forms.append(form)
        guard keep() else {
            problem = "Telefone nepavyko įrašyti juodraščio, todėl pakeitimai neišsiųsti. Gal trūksta vietos"
            return
        }
        do {
            let answer = try await api.run(TaskCalls.changeProject(project.id, changes))
            guard model.api === api else { return }
            finish(answer, undo: [answer["undo_id"].string, undo])
        } catch APIError.unauthorized {
            if model.api === api { model.expire() }
        } catch {
            guard model.api === api else { return }
            problem = "\(id == nil ? "Projektas sukurtas, bet vėlesni pakeitimai neišsaugoti" : "Pakeitimai neišsaugoti"). \(TaskCenter.words(error))"
            center.changed()
            offer(error)
        }
    }

    /// The server said no in its own words: this request wrote nothing.
    private static func isRefusal(_ error: any Error) -> Bool {
        if case APIError.refused(let refusal) = error { return refusal.status < 500 }
        return false
    }

    /// Too many active ones: asks which of them gives way.
    private func offer(_ error: any Error) {
        if case APIError.refused(let refusal) = error, refusal.code.hasPrefix("limit_"), !refusal.choices.isEmpty { crowded = refusal }
    }

    private func finish(_ answer: JSON, undo: [String?]) {
        var said = "\(id == nil ? "Sukurta" : "Išsaugota"): \(form.title)"
        if let linked = answer["linked"].int, linked > 0 { said = "Pririšta užduočių: \(linked)" }
        if let left = answer["notices"].array.first(where: { $0["code"].string == "open_steps" })?["count"].int { said = "Projekte liko atvirų užduočių: \(left)" }
        center.say(said, undo: undo.compactMap { $0 }, rows: [])
        center.changed()
        forget()
        dismiss()
    }
}
