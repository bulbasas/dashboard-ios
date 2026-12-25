import Foundation

/// The columns of the board: the statuses of the server under the names of the web app.
public enum BoardColumn: String, CaseIterable, Identifiable, Hashable, Sendable {
    case inbox, someday, todo, doing, analysis, waiting, done

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inbox: return "Gautieji"
        case .someday: return "Idėjos"
        case .todo: return "Daryti"
        case .doing: return "Daroma"
        case .analysis: return "Analizė"
        case .waiting: return "Laukiama"
        case .done: return "Atlikta"
        }
    }

    /// A status this app does not know lands in the inbox: a card never vanishes.
    public init(status: String?) {
        self = status == "cancelled" ? .done : status.flatMap(BoardColumn.init(rawValue:)) ?? .inbox
    }

    /// The columns of a queue on this server.
    public static func of(_ queue: BoardQueue, _ features: ServerFeatures) -> [BoardColumn] {
        allCases.filter { column in
            switch column {
            case .analysis: return queue != .me && features.claudeStages
            case .someday: return queue != .claude || features.claudeStages
            default: return true
            }
        }
    }
}

/// A task on the board.
public struct BoardCard: Identifiable, Equatable, Sendable {
    public let id: Int
    public let json: JSON
    /// The server does not link the tasks of Claude by their folders: the card goes by the name of its folder.
    let byFolder: Bool

    public init?(_ json: JSON, byFolder: Bool = false) {
        guard let id = json["id"].int else { return nil }
        self.id = id
        self.json = json
        self.byFolder = byFolder
    }

    public var title: String { json["title"].string ?? "Be pavadinimo" }
    public var column: BoardColumn { BoardColumn(status: json["status"].string) }
    public var isClaude: Bool { json["queue"].string == "claude" }
    public var isCancelled: Bool { json["status"].string == "cancelled" }
    public var inFocus: Bool { json["in_focus"].bool }
    public var priority: Int { json["priority"].int ?? 3 }
    public var due: String? { json["due"].string.map { String($0.prefix(10)) } }
    public var overdue: Bool { json["due_flag"].string == "overdue" }
    public var waitingOn: String? { json["waiting_on"].string }
    /// A task of Claude that stands still because of the owner.
    public var waitsOwner: Bool { json["waits_owner"].bool }
    public var result: String? { json["result"].string ?? json["close_note"].string }

    /// "T-12": the number of a task in the queue of Claude.
    public var number: String? { isClaude ? json["board_id"].string : nil }

    /// The project the task is linked to.
    public var project: Int? { json["project_id"].int }

    /// The name of the project; without a link, a task of Claude goes by the name the server gives it or by its folder.
    public var projectName: String? {
        if let title = json["project"].string { return title }
        guard isClaude, byFolder else { return nil }
        return json["project_name"].string ?? json["folder"].string.flatMap(Self.name(ofFolder:))
    }

    static func name(ofFolder folder: String) -> String? {
        folder.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init)
    }

    /// The page of the session that works on it; only https is ever opened.
    public var session: URL? {
        guard isClaude, let url = json["remote_control_url"].string.flatMap({ URL(string: $0) }),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    /// The first letters of the session, as the web app shows it.
    public var sessionName: String? {
        isClaude ? json["session_id"].string.map { String($0.prefix(8)) } : nil
    }

    /// What a finger drags.
    public var ticket: String { "task:\(id)" }

    public static func id(ofTicket ticket: String) -> Int? {
        ticket.hasPrefix("task:") ? Int(ticket.dropFirst(5)) : nil
    }

    /// The main ones of today, then by priority and by the due date, as the server has them.
    static func byPriority(_ a: BoardCard, _ b: BoardCard) -> Bool {
        if a.inFocus != b.inFocus { return a.inFocus }
        if a.priority != b.priority { return a.priority < b.priority }
        let (x, y) = (a.due ?? "9999", b.due ?? "9999")
        return x == y ? a.id < b.id : x < y
    }

    /// The newest first; one that was closed a moment ago has no time yet.
    static func byClosing(_ a: BoardCard, _ b: BoardCard) -> Bool {
        let (x, y) = (a.json["closed_at"].string ?? "9999", b.json["closed_at"].string ?? "9999")
        return x == y ? a.id > b.id : x > y
    }
}

/// Which project the board shows.
public enum ProjectFilter: Hashable, Sendable {
    case all, none, project(Int)
    /// Tasks of Claude without a link, by the name of their project.
    case name(String)

    /// How the choice is kept on the phone.
    public var saved: String {
        switch self {
        case .all: return ""
        case .none: return "-"
        case .project(let id): return "p:\(id)"
        case .name(let name): return "n:\(name.lowercased())"
        }
    }

    public init(saved: String) {
        if saved == "-" {
            self = .none
        } else if saved.hasPrefix("p:"), let id = Int(saved.dropFirst(2)) {
            self = .project(id)
        } else if saved.hasPrefix("n:"), saved.count > 2 {
            self = .name(String(saved.dropFirst(2)).lowercased())
        } else {
            self = .all
        }
    }

    /// The choice on a server where every task is in a project or in none: a name from an older server means nothing there.
    public func fitting(_ features: ServerFeatures) -> ProjectFilter {
        if case .name = self, features.projects { return .all }
        return self
    }

    init(of card: BoardCard) {
        if let id = card.project {
            self = .project(id)
        } else {
            self = card.projectName.map { .name($0.lowercased()) } ?? ProjectFilter.none
        }
    }

    public func takes(_ card: BoardCard) -> Bool {
        self == .all || ProjectFilter(of: card) == self
    }

    public struct Option: Identifiable, Equatable, Sendable {
        public let filter: ProjectFilter
        public let title: String
        public let count: Int

        public var id: ProjectFilter { filter }
    }

    /// What can be chosen: the open projects and whatever the cards name; the count is of open tasks. The chosen one is always there.
    public static func options(_ cards: [BoardCard], projects: [ProjectInfo], chosen: ProjectFilter) -> [Option] {
        var titles: [ProjectFilter: String] = [:]
        var counts: [ProjectFilter: Int] = [:]
        for project in projects where !project.status.isClosed || chosen == .project(project.id) { titles[.project(project.id)] = project.title }
        for card in cards {
            let filter = ProjectFilter(of: card)
            if filter == .none { titles[filter] = "Be projekto" } else if titles[filter] == nil { titles[filter] = card.projectName }
            if card.column != .done { counts[filter, default: 0] += 1 }
        }
        if chosen != .all, titles[chosen] == nil {
            switch chosen {
            case .project(let id): titles[chosen] = "Projektas #\(id)"
            case .name(let name): titles[chosen] = name
            default: titles[chosen] = "Be projekto"
            }
        }
        return titles.map { Option(filter: $0.key, title: $0.value, count: counts[$0.key] ?? 0) }.sorted { a, b in
            if (a.filter == .none) != (b.filter == .none) { return b.filter == .none }
            if a.count != b.count { return a.count > b.count }
            return a.title == b.title ? a.filter.saved < b.filter.saved : a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }
}

/// The cards moved on the phone: they stand in the new column at once and stay there until a list comes that knows of it.
public struct BoardMoves: Equatable, Sendable {
    private struct Known: Equatable {
        /// The task as the server gave it back: the next move starts from it.
        var card: BoardCard?
        var column: BoardColumn
        /// The version of the data that has the move.
        var version: Int
    }

    /// What the server has said and no list has shown yet.
    private var known: [Int: Known] = [:]
    /// On the way: the server has not answered.
    private var going: [Int: BoardColumn] = [:]
    /// A change of these is being taken back.
    private var held: Set<Int> = []

    public init() {}

    public func column(of card: BoardCard) -> BoardColumn {
        going[card.id] ?? known[card.id]?.column ?? card.column
    }

    /// The card with what the server said after the move.
    public func latest(_ card: BoardCard) -> BoardCard {
        known[card.id]?.card.map { BoardCard($0.json, byFolder: card.byFolder) ?? card } ?? card
    }

    /// The server has not answered yet: such a card does not move again.
    public func isBusy(_ id: Int) -> Bool {
        going[id] != nil || held.contains(id)
    }

    public mutating func start(_ id: Int, to column: BoardColumn) {
        going[id] = column
    }

    public mutating func confirm(_ id: Int, version: Int, card: BoardCard? = nil) {
        guard let column = going.removeValue(forKey: id) else { return }
        known[id] = Known(card: card, column: column, version: version)
    }

    /// The server refused because the task was changed elsewhere, and gave it as it is now: it stands where it really is.
    public mutating func settle(_ now: BoardCard, version: Int) {
        going[now.id] = nil
        known[now.id] = Known(card: now, column: now.column, version: version)
    }

    /// The move did not get through: the card stands where the server had it before, an earlier move included.
    public mutating func drop(_ id: Int) {
        going[id] = nil
    }

    /// The last change of these is being taken back: they do not move meanwhile.
    public mutating func hold(_ ids: [Int]) {
        held.formUnion(ids)
    }

    /// The end of it. Taken back: the cards stand where the list has them.
    public mutating func release(_ ids: [Int], undone: Bool) {
        held.subtract(ids)
        if undone { ids.forEach { known[$0] = nil } }
    }

    /// A list that was asked for at this version has come, with these cards. It says nothing of the others.
    public mutating func fresh(_ version: Int, _ ids: [Int]) {
        for id in ids {
            if let mark = known[id], mark.version <= version { known[id] = nil }
        }
    }

    /// Moved cards that are in none of the lists: one was closed, and the list of the closed did not come.
    public func missing(from cards: [BoardCard], _ queue: BoardQueue) -> [BoardCard] {
        let ids = Set(cards.map(\.id))
        return known.values.compactMap(\.card).filter { !ids.contains($0.id) && (queue == .all || $0.isClaude == (queue == .claude)) }.sorted { $0.id < $1.id }
    }
}

/// What the server gave for a board, by whichever way it was asked.
public struct BoardData: Equatable, Sendable {
    public let cards: [BoardCard]
    /// How many cards of a column the server has and did not send.
    public let hidden: [BoardColumn: Int]

    /// The answer of the board.
    public init(board: JSON) {
        var cards: [BoardCard] = []
        var hidden: [BoardColumn: Int] = [:]
        for column in board["columns"].array {
            let items = column["items"].array.compactMap { BoardCard($0) }
            cards += items
            if let count = column["count"].int, count > items.count { hidden[BoardColumn(status: column["key"].string)] = count - items.count }
        }
        self.cards = cards
        self.hidden = hidden
    }

    /// Two lists of an older server.
    public init(open: JSON, closed: JSON) {
        let done = closed["items"].array.compactMap { BoardCard($0, byFolder: true) }
        cards = open["items"].array.compactMap { BoardCard($0, byFolder: true) } + done
        let more = (closed["total"].int ?? 0) - done.count
        hidden = more > 0 ? [.done: more] : [:]
    }
}

public struct BoardLane: Identifiable, Equatable, Sendable {
    public let column: BoardColumn
    public let cards: [BoardCard]

    public var id: BoardColumn { column }
}

/// What a move to a column means.
public enum BoardStep: Equatable, Sendable {
    case nothing
    /// Such a card has no place there; the text says why.
    case refused(String)
    /// First the words: what is waited for, or what came out of it.
    case ask
    case send(JSON)
}

public enum Board {
    /// The cards of both lists by columns. A column the server may not know still shows when it has cards.
    public static func lanes(_ cards: [BoardCard], queue: BoardQueue, features: ServerFeatures, filter: ProjectFilter, moves: BoardMoves) -> [BoardLane] {
        var seen: Set<Int> = []
        var by: [BoardColumn: [BoardCard]] = [:]
        // A task closed between two answers is in both lists.
        for card in cards where filter.takes(moves.latest(card)) && seen.insert(card.id).inserted {
            by[moves.column(of: card), default: []].append(moves.latest(card))
        }
        let usual = Set(BoardColumn.of(queue, features))
        return BoardColumn.allCases.filter { usual.contains($0) || by[$0] != nil }.map { column in
            BoardLane(column: column, cards: (by[column] ?? []).sorted(by: column == .done ? BoardCard.byClosing : BoardCard.byPriority))
        }
    }

    /// Where a card may go from where it stands.
    public static func targets(_ card: BoardCard, from: BoardColumn, _ features: ServerFeatures) -> [BoardColumn] {
        BoardColumn.of(card.isClaude ? .claude : .me, features).filter { $0 != from }
    }

    public static func step(_ card: BoardCard, from: BoardColumn, to column: BoardColumn, _ features: ServerFeatures) -> BoardStep {
        if from == column { return .nothing }
        guard targets(card, from: from, features).contains(column) else {
            return .refused(card.isClaude ? "Serveris šios būsenos Claude užduotims dar neturi" : "„\(column.title)“ yra tik Claude užduotims")
        }
        switch column {
        case .waiting, .done: return .ask
        default: return .send(.object(["status": .string(column.rawValue)]))
        }
    }

    /// What the server would not take as it is. A task called off meanwhile has to be opened before it is done.
    public static func problem(_ column: BoardColumn, _ text: String, _ card: BoardCard? = nil) -> String? {
        if column == .done, card?.isCancelled == true { return "Užduotis atšaukta. Pirma grąžink ją į darbus" }
        return column == .waiting ? text.tooLong("Tekstas", 500) : text.tooLong("Rezultatas", 10000)
    }

    /// The answer as the fields of the change. What is waited for has to be said, the result does not.
    public static func answer(_ column: BoardColumn, _ text: String) -> JSON? {
        let text = text.trimmed
        if column == .waiting {
            return text.isEmpty ? nil : .object(["status": .string("waiting"), "waiting_on": .string(text.clipped(500))])
        }
        var fields: [String: JSON] = ["status": .string("done")]
        if !text.isEmpty { fields["result"] = .string(text.clipped(10000)) }
        return .object(fields)
    }
}
