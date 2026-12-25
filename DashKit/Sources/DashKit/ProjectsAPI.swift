import Foundation

// Everything the app asks the server about projects and the board, and how the answers are read, is in this file.
// The contract is docs/PROJECTS-API.md of the server. A server from before it has no board, no move and no link of its own:
// it is asked in the older words (docs/PROJECTS-APP.md).

/// One request to the server.
public struct ServerCall: Equatable, Sendable {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var body: JSON?

    public init(_ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
    }
}

/// Whose tasks: the owner's own ones, the queue of Claude, or both.
public enum BoardQueue: String, CaseIterable, Sendable {
    case me, claude, all
}

public enum TaskCalls {
    /// The largest page the server gives.
    public static let page = 200
    /// The closed tasks a board shows.
    public static let closedShown = 50

    /// The open tasks. A server from before the queue of Claude does not know the word, so the own ones go without it.
    public static func open(_ queue: BoardQueue, project: Int? = nil) -> ServerCall {
        list(["view": "all", "limit": "\(page)"], queue, project)
    }

    /// The closed tasks, the newest first.
    public static func closed(_ queue: BoardQueue, project: Int? = nil) -> ServerCall {
        list(["view": "archive", "limit": "\(closedShown)"], queue, project)
    }

    private static func list(_ query: [String: String], _ queue: BoardQueue, _ project: Int?) -> ServerCall {
        var query = query
        if queue != .me { query["queue"] = queue.rawValue }
        if let project { query["project"] = "\(project)" }
        return ServerCall("GET", "/api/tasks", query: query)
    }

    /// The board; `project` 0 is "in no project". Only a server with the projects of both queues has it.
    public static func board(_ queue: BoardQueue, project: Int? = nil) -> ServerCall {
        var query = ["scope": queue.rawValue, "done_limit": "\(closedShown)"]
        if let project { query["project"] = "\(project)" }
        return ServerCall("GET", "/api/tasks/board", query: query)
    }

    /// A move with what the phone has seen, so a card changed elsewhere is not overwritten. `fields` are the ones of a change.
    /// `leavesFocus`: out of the main ones of today with the same move; only where the server knows the word.
    public static func move(_ card: BoardCard, _ fields: JSON, leavesFocus: Bool = false) -> ServerCall {
        var body = fields.object
        if leavesFocus { body["focus"] = .bool(false) }
        body["to"] = body.removeValue(forKey: "status")
        if let status = card.json["status"].string { body["from"] = .string(status) }
        if let stamp = card.json["updated_at"].string { body["updated_at"] = .string(stamp) }
        // The server takes no move without a word of what was seen.
        if body["from"] == nil && body["updated_at"] == nil { body["from"] = .string(card.column.rawValue) }
        return ServerCall("POST", "/api/tasks/\(card.id)/move", body: .object(body))
    }

    /// The same move as a change of the task, for a server whose move has no word for the main ones of today.
    public static func moveOutOfFocus(_ card: BoardCard, _ fields: JSON) -> ServerCall {
        let seen = move(card, fields).body?.object ?? [:]
        var expect: [String: JSON] = [:]
        expect["status"] = seen["from"]
        expect["updated_at"] = seen["updated_at"]
        return changeTask(card.id, fields.merging(.object(["focus": .bool(false), "expect": .object(expect)])))
    }

    /// How many tasks one link takes.
    public static let linkedAtOnce = 100

    /// Many tasks at once, all or none.
    public static func link(tasks ids: [Int], project: Int?) -> ServerCall {
        ServerCall("POST", "/api/tasks/link", body: .object(["ids": .array(ids.map { .number(Double($0)) }), "project": project.map { .number(Double($0)) } ?? .null]))
    }

    public static let overview = ServerCall("GET", "/api/tasks/overview")
    public static let projects = ServerCall("GET", "/api/tasks/projects", query: ["status": "all"])

    public static func project(_ id: Int) -> ServerCall {
        ServerCall("GET", "/api/tasks/projects/\(id)")
    }

    public static func addProject(_ fields: JSON) -> ServerCall {
        ServerCall("POST", "/api/tasks/projects", body: fields)
    }

    public static func changeProject(_ id: Int, _ fields: JSON) -> ServerCall {
        ServerCall("PATCH", "/api/tasks/projects/\(id)", body: fields)
    }

    public static func changeTask(_ id: Int, _ fields: JSON) -> ServerCall {
        ServerCall("PATCH", "/api/tasks/\(id)", body: fields)
    }

    /// The project of a new task. Taken off by hand on the page of a project it is a plain "none", which also keeps
    /// the server from choosing by the folder; when nobody spoke of a project, nothing is said.
    public static func projectOfNew(_ chosen: Int?, offered: Int?) -> JSON? {
        if let chosen { return .number(Double(chosen)) }
        return offered == nil ? nil : .null
    }

    /// The project of a saved task as a change; nothing when it stays, also in a closed one.
    public static func projectChange(from was: Int?, to now: Int?) -> JSON? {
        if was == now { return nil }
        return now.map { .number(Double($0)) } ?? .null
    }

    /// Nothing was closed because the task was closed before: the server says so only in a warning.
    public static func tickedNothing(_ answer: JSON) -> Bool {
        !answer["completed"].isNull && answer["completed"].array.isEmpty
    }

    /// Puts a task into a project, or takes it out of the one it is in.
    public static func link(task id: Int, project: Int?) -> ServerCall {
        changeTask(id, .object(["project": project.map { .number(Double($0)) } ?? .null]))
    }

    public static func undo(_ id: String) -> ServerCall {
        ServerCall("POST", "/api/tasks/undo", body: .object(["undo_id": .string(id)]))
    }
}

/// What this server can do, read from its overview.
public struct ServerFeatures: Equatable, Sendable {
    /// It has the queue of Claude. Unknown counts as yes: the list itself will tell.
    public var claude = true
    /// The queue of Claude has ideas and the analysis.
    public var claudeStages = false
    /// It has the board, the kinds of projects and the names tasks find them by.
    public var projects = false
    // The next three only by the word of the overview: a server that does not say them refuses the fields.
    /// A move takes `focus`.
    public var moveFocus = false
    /// A new project takes `client_id`: the same request again makes no second one.
    public var projectKey = false
    /// A new project takes `pause_id`.
    public var projectPause = false

    public init() {}

    /// A server that answered with its board, and said nothing more.
    public static let current: ServerFeatures = {
        var all = ServerFeatures()
        all.learn(board: true)
        return all
    }()

    public init(overview: JSON) {
        let words = Set(overview["features"].array.compactMap(\.string))
        projects = words.contains("board") && words.contains("project_kinds")
        moveFocus = words.contains("move_focus")
        projectKey = words.contains("project_client_id")
        projectPause = words.contains("project_pause_id")
        if projects {
            claudeStages = true
            return
        }
        guard !overview["counts"].isNull else { return }
        let queue = overview["claude_queue"]
        claude = !queue.isNull
        claudeStages = queue["analysis"].int != nil
    }

    /// A newer overview. A server between the two has the board and does not say so: what the board told stays.
    public mutating func learn(overview: JSON) {
        let had = projects
        self = ServerFeatures(overview: overview)
        if had { learn(board: true) }
    }

    /// The board answered, or turned out not to be there.
    public mutating func learn(board: Bool) {
        projects = board
        if board {
            claude = true
            claudeStages = true
        }
    }
}

/// A list that comes in pages, put together into one answer.
public struct Pages: Sendable {
    private var first: JSON = .null
    private var items: [JSON] = []
    private var ids: Set<Int> = []
    private var offset = 0
    private var more = false

    public init() {}

    /// Takes a page; gives the offset of the next one, if there is any.
    public mutating func add(_ page: JSON) -> Int? {
        if first.isNull { first = page }
        // A list that changed between two pages may repeat a row.
        for item in page["items"].array {
            if let id = item["id"].int, !ids.insert(id).inserted { continue }
            items.append(item)
        }
        more = page["more"].bool
        guard more, let next = page["next_offset"].int, next > offset else { return nil }
        offset = next
        return next
    }

    public var joined: JSON {
        first.merging(.object(["items": .array(items), "more": .bool(more)]))
    }
}

/// Why the server refused a change of a task or a project, in the words of the screens.
public struct Refusal: Equatable, Sendable {
    public struct Choice: Equatable, Sendable, Identifiable {
        public let id: Int
        public let title: String
    }

    public let status: Int
    public let code: String
    public let field: String?
    public let limit: Int?
    /// Over a limit: what may give way.
    public let choices: [Choice]
    /// The task as it is now, when it was changed elsewhere in the meantime.
    public let now: BoardCard?
    /// The key of a new project was used before.
    public let used: Used?

    public enum Used: Equatable, Sendable {
        /// For this project, with other fields.
        case changed(ProjectInfo?)
        /// For one that was taken back.
        case undone
    }

    /// None when the answer has no code: then it is not the tasks that answered.
    public init?(status: Int, answer: JSON) {
        let error = answer["error"]
        guard let code = error["code"].string else { return nil }
        self.status = status
        self.code = code
        field = error["field"].string
        limit = error["details"]["limit"].int
        now = BoardCard(error["details"]["item"])
        switch (field, error["details"]["reason"].string) {
        case ("client_id", "changed"): used = .changed(ProjectInfo(error["details"]["project"]))
        case ("client_id", "undone"): used = .undone
        default: used = nil
        }
        choices = error["details"]["items"].array.compactMap { item in
            item["id"].int.map { Choice(id: $0, title: item["title"].string ?? "#\($0)") }
        }
    }

    public var text: String {
        switch code {
        case "limit_focus": return "Svarbiausių jau yra \(limit ?? 3). Pirma kurią nors nuimk"
        case "limit_doing": return "Vienu metu daroma ne daugiau kaip \(limit ?? 2). Pirma kurią nors pristabdyk"
        case "limit_projects": return "Aktyvių projektų jau yra \(limit ?? 5). Pirma kurį nors pristabdyk"
        case "limit_area_projects": return "Šioje srityje daugiau aktyvių projektų nebetelpa. Pirma kurį nors pristabdyk"
        case "stale": return "Užduotis tuo metu buvo pakeista kitur" + (now.map { $0.isCancelled ? " ir dabar yra atšaukta" : " ir dabar yra „\($0.column.title)“" } ?? "") + ". Peržiūrėk ir bandyk dar kartą"
        case "not_found": return "Nerasta: gal jau ištrinta ar perkelta"
        case "conflict" where used == .undone: return "Šis projektas jau buvo sukurtas ir paskui atšauktas. Jei jo vis dar reikia, išsaugok dar kartą: bus sukurtas naujas"
        case "conflict" where used != nil: return "Šis projektas jau sukurtas su ankstesniais duomenimis"
        case "conflict" where field == "aliases": return "Toks aplankas ar vardas jau priklauso kitam projektui"
        case "conflict" where status == 503: return "Serveris užimtas. Bandyk dar kartą po kelių sekundžių"
        case "conflict": return "Tuo pat metu kažkas pakeitė. Atnaujink ir bandyk dar kartą"
        case "duplicate": return "Tokia jau yra"
        case "ambiguous": return "Atitinka kelis įrašus"
        case "cycle": return "Užduotys lauktų viena kitos"
        case "invalid_transition" where field == "project": return "Projektas uždarytas. Pirma jį vėl atidaryk"
        case "invalid_transition": return "Dabartinė būsena to neleidžia"
        case "forbidden": return "Neleidžiama"
        case "validation" where field == "pause_id": return "To, ką pasirinkai, pristabdyti nebegalima. Bandyk dar kartą"
        case "validation": return field.map { "Serveris nepriėmė lauko „\(Self.names[$0] ?? $0)“" } ?? "Serveris nepriėmė duomenų"
        default: return "Serverio klaida \(status)"
        }
    }

    /// The same after "undo": trying again would not help there.
    public var undoText: String {
        switch code {
        case "conflict" where status != 503: return "Po to jau pakeista kas nors kita"
        case "invalid_transition": return "Tai jau atšaukta"
        default: return text
        }
    }

    private static let names = [
        "title": "Pavadinimas", "status": "Būsena", "area": "Sritis", "project": "Projektas", "priority": "Prioritetas", "due": "Terminas",
        "when": "Diena", "when_time": "Laikas", "waiting_on": "Ko laukiama", "result": "Rezultatas", "reason": "Priežastis", "focus": "Svarbiausia",
        "outcome": "Rezultatas", "why": "Kodėl", "notes": "Pastabos", "estimate_min": "Trukmė", "repeat": "Kartojimas",
        "aliases": "Aplankai ir vardai", "kind": "Rūšis",
    ]
}

public enum ProjectStatus: String, CaseIterable, Codable, Sendable {
    case active, plan, idea, paused, done, cancelled

    public var title: String {
        switch self {
        case .active: return "Aktyvus"
        case .plan: return "Planas"
        case .idea: return "Idėja"
        case .paused: return "Pauzė"
        case .done: return "Baigtas"
        case .cancelled: return "Atšauktas"
        }
    }

    /// The heading over the projects of this kind.
    public var group: String {
        switch self {
        case .active: return "Aktyvūs"
        case .plan: return "Planuojami"
        case .idea: return "Idėjos"
        case .paused: return "Pristabdyti"
        case .done: return "Baigti"
        case .cancelled: return "Atšaukti"
        }
    }

    public var isClosed: Bool { self == .done || self == .cancelled }
}

public enum ProjectKind: String, CaseIterable, Codable, Sendable {
    /// Has an end and takes a place among the active ones.
    case goal
    /// Goes on: a program, a site. Takes no place.
    case program

    public var title: String { self == .goal ? "Tikslas" : "Programa" }
}

/// A project as the server sends it.
public struct ProjectInfo: Identifiable, Equatable, Sendable {
    public let id: Int
    public let title: String
    /// None on a server that does not tell them apart.
    public let kind: ProjectKind?
    /// Folders and names by which tasks of Claude come into it by themselves.
    public let aliases: [String]
    /// A word this app does not know counts as a plan.
    public let status: ProjectStatus
    public let area: String?
    public let areaName: String?
    public let areaEmoji: String?
    public let priority: Int
    public let due: String?
    public let outcome: String?
    public let why: String?
    public let notes: String?
    public let done: Int
    public let total: Int
    public let nextStep: String?
    /// Tasks that stand still because of the owner.
    public let waitsOwner: Int

    public init?(_ json: JSON) {
        guard let id = json["id"].int else { return nil }
        self.id = id
        title = json["title"].string ?? "Be pavadinimo"
        kind = json["kind"].string.flatMap(ProjectKind.init(rawValue:))
        aliases = json["aliases"].array.compactMap(\.string)
        waitsOwner = json["waits_owner_count"].int ?? 0
        status = json["status"].string.flatMap(ProjectStatus.init(rawValue:)) ?? .plan
        area = json["area"].string
        areaName = json["area_name"].string
        areaEmoji = json["area_emoji"].string
        priority = json["priority"].int ?? 3
        due = json["due"].string.map { String($0.prefix(10)) }
        outcome = json["outcome"].string
        why = json["why"].string
        notes = json["notes"].string
        done = max(json["done_count"].int ?? 0, 0)
        total = max(json["total_count"].int ?? 0, done)
        nextStep = json["next_step"]["title"].string
    }

    /// What a task may be put into: the open ones, and the one it is in or was given in a draft even when that is closed.
    public static func choices(_ list: [ProjectInfo], own: Int?, picked: Int?) -> [ProjectInfo] {
        list.filter { !$0.status.isClosed || $0.id == own || $0.id == picked }
    }

    public static func list(_ answer: JSON) -> [ProjectInfo] {
        answer["items"].array.compactMap(ProjectInfo.init)
    }
}

/// The form of a project, a new one or a saved one.
public struct ProjectForm: Codable, Equatable, Sendable {
    public var title = ""
    /// None: this server does not know the kinds, and nothing about them is sent.
    public var kind: ProjectKind?
    /// One in a line.
    public var aliases = ""
    public var status = ProjectStatus.plan
    public var area = ""
    public var priority = 3
    public var due: String?
    public var outcome = ""
    public var why = ""
    public var notes = ""
    /// Why it was called off, or how it ended.
    public var reason = ""

    public init() {}

    /// The form of a new project; the kind only where the server knows it.
    public init(kinds: Bool) {
        kind = kinds ? .goal : nil
    }

    public init(_ project: ProjectInfo) {
        title = project.title
        kind = project.kind
        aliases = project.aliases.joined(separator: "\n")
        status = project.status
        area = project.area ?? ""
        priority = project.priority
        due = project.due
        outcome = project.outcome ?? ""
        why = project.why ?? ""
        notes = project.notes ?? ""
    }

    /// The statuses a new project may begin with.
    public static let beginnings: [ProjectStatus] = [.idea, .plan, .active]

    /// The statuses a saved project may get: a closed one is opened before it is closed in another way.
    public static func choices(from status: ProjectStatus) -> [ProjectStatus] {
        ProjectStatus.allCases.filter { !status.isClosed || !$0.isClosed || $0 == status }
    }

    /// What keeps the form from being saved.
    public func problem(from old: ProjectForm? = nil) -> String? {
        if title.trimmed.isEmpty { return "Pavadinimas negali būti tuščias" }
        if status == .cancelled && old?.status != .cancelled && reason.trimmed.isEmpty { return "Parašyk, kodėl projektas atšaukiamas" }
        let names = names
        if kind != nil, names.count > 20 { return "Aplankų ir vardų telpa 20, dabar yra \(names.count)" }
        return title.tooLong("Pavadinimas", 200) ?? outcome.tooLong("Rezultatas", 4000) ?? why.tooLong("Laukas „Kodėl“", 4000) ?? notes.tooLong("Pastabos", 20000)
            ?? reason.tooLong("Priežastis", 500) ?? names.lazy.compactMap { $0.tooLong("Aplankas ar vardas", 500) }.first
    }

    /// The fields of a new project.
    public func created() -> JSON {
        var fields = ProjectForm().different(self)
        fields["title"] = .string(title.trimmed.clipped(200))
        if let kind { fields["kind"] = .string(kind.rawValue) }
        fields["status"] = .string(status.rawValue)
        fields["source"] = .string("manual")
        return .object(fields)
    }

    /// Only what was changed.
    public func changes(from old: ProjectForm) -> JSON {
        .object(old.different(self))
    }

    /// The changes of a draft over the project as it is now: only what was typed replaces it.
    public func rebased(from old: ProjectForm, onto now: ProjectForm) -> ProjectForm {
        var form = now
        func take<T: Equatable>(_ path: WritableKeyPath<ProjectForm, T>) {
            if self[keyPath: path] != old[keyPath: path] { form[keyPath: path] = self[keyPath: path] }
        }
        take(\.title)
        take(\.kind)
        take(\.aliases)
        take(\.status)
        take(\.area)
        take(\.priority)
        take(\.due)
        take(\.outcome)
        take(\.why)
        take(\.notes)
        take(\.reason)
        return form
    }

    /// The lines of the aliases, without the empty and the repeated ones.
    private var names: [String] {
        var seen: Set<String> = []
        return aliases.split(whereSeparator: \.isNewline).map { String($0).trimmed }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    private func different(_ new: ProjectForm) -> [String: JSON] {
        var fields: [String: JSON] = [:]
        func put(_ key: String, _ before: String, _ now: String, _ limit: Int) {
            let now = now.trimmed.clipped(limit)
            if now != before.trimmed { fields[key] = now.isEmpty ? .null : .string(now) }
        }
        put("title", title, new.title, 200)
        put("area", area, new.area, 100)
        put("due", due ?? "", new.due ?? "", 10)
        put("outcome", outcome, new.outcome, 4000)
        put("why", why, new.why, 4000)
        put("notes", notes, new.notes, 20000)
        if let kind = new.kind, kind != self.kind { fields["kind"] = .string(kind.rawValue) }
        if new.kind != nil, names != new.names { fields["aliases"] = .array(new.names.map { .string($0) }) }
        if priority != new.priority { fields["priority"] = .number(Double(new.priority)) }
        if status != new.status {
            fields["status"] = .string(new.status.rawValue)
            let reason = new.reason.trimmed.clipped(500)
            if new.status.isClosed && !reason.isEmpty { fields["reason"] = .string(reason) }
        }
        return fields
    }
}

/// How a new project goes to the server so that a lost answer makes no second one.
public enum ProjectStep: Equatable, Sendable {
    case send(JSON)
    /// The last try had no answer: the very same request again. The server makes the project now or gives the one it made then.
    case again(JSON)
    /// The last try had no answer and the server knows no keys: first the list of projects has to be read.
    case look
    /// It is there under this number: only changes go out.
    case change(Int)

    /// `key` is of this project for all its tries. Neither it nor `pausing` goes to a server that did not say it takes them.
    public static func next(_ form: ProjectForm, sent: ProjectSent?, key: String, pausing: Int? = nil, _ features: ServerFeatures) -> ProjectStep {
        let new = fields(form, key: key, pausing: pausing, features)
        guard let sent else { return .send(new) }
        if let made = sent.made { return .change(made) }
        guard features.projectKey, sent.hasKey, let old = sent.fields else { return .look }
        // The key is the same: if an earlier try got through, the server says so.
        if sent.refused { return .send(new) }
        return old["pause_id"].isNull || features.projectPause ? .again(old) : .look
    }

    public static func fields(_ form: ProjectForm, key: String, pausing: Int? = nil, _ features: ServerFeatures) -> JSON {
        var fields = form.created().object
        if features.projectKey { fields["client_id"] = .string(key) }
        // Only an active goal takes a place that another one can give.
        if features.projectPause, form.status == .active, form.kind != .program, let pausing { fields["pause_id"] = .number(Double(pausing)) }
        return .object(fields)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The words for a text the server would not take whole.
    func tooLong(_ name: String, _ limit: Int) -> String? {
        let count = trimmed.utf16.count
        return count > limit ? "\(name): telpa \(limit) ženklų, dabar yra \(count)" : nil
    }

    /// The server counts UTF-16 units; a letter is never cut in two.
    func clipped(_ limit: Int) -> String {
        if utf16.count <= limit { return self }
        var out = ""
        var length = 0
        for ch in self {
            length += ch.utf16.count
            if length > limit { break }
            out.append(ch)
        }
        return out
    }
}
