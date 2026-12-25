import Foundation

private func blank(_ text: String) -> Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

/// What to do with the draft of a form at this moment.
public enum DraftStep: Equatable, Sendable {
    case keep, drop, wait

    /// `opened`: the form shows what it should, an older draft included. `finished`: saved or thrown away.
    public static func next(opened: Bool, finished: Bool, changed: Bool) -> DraftStep {
        if !opened || finished { return .wait }
        return changed ? .keep : .drop
    }
}

/// What the server said to a new entry.
public enum EntryAnswer: Equatable, Sendable {
    case saved
    /// An earlier try had got through and only its answer was lost: what was typed since goes as a change of that entry.
    case change(id: Int, stamp: String?)
    /// The entry of the earlier try is in the bin by now: this one needs a number of its own.
    case anew

    public init(_ answer: JSON) {
        let entry = answer["entry"]
        guard answer["repeated"].bool, let id = entry["id"].int else {
            self = .saved
            return
        }
        self = entry["deleted_at"].string == nil ? .change(id: id, stamp: entry["updated_at"].string) : .anew
    }
}

/// A diary entry that was typed and not sent yet: a new one, or the changes of a saved one.
public struct DiaryDraft: Codable, Equatable, Sendable {
    public struct Link: Codable, Equatable, Sendable {
        public var key: String
        public var title: String

        public init(key: String, title: String) {
            self.key = key
            self.title = title
        }
    }

    /// The day of the entry: a draft never moves to another one.
    public var day: String
    /// The same for every try, also after a restart, so a lost answer makes no second entry.
    public var clientID: String
    /// The saved entry this is a change of, and its version when the change was begun; none for a new entry.
    public var entry: Int?
    public var stamp: String?
    public var title = ""
    public var text = ""
    /// "08:30", or none.
    public var time: String?
    public var rating = 0
    public var tags = ""
    public var people = ""
    public var place = ""
    /// Pictures by their names in the app: "m:" is a file of the diary, "p:" a photo in the copy of the phone.
    public var media: [String] = []
    public var links: [Link] = []

    public init(day: String, clientID: String, entry: Int? = nil, stamp: String? = nil) {
        self.day = day
        self.clientID = clientID
        self.entry = entry
        self.stamp = stamp
    }

    /// Nothing worth keeping; the time and the ticked things of the day do not count.
    public var isEmpty: Bool {
        blank(title) && blank(text) && blank(tags) && blank(people) && blank(place) && rating == 0 && media.isEmpty
    }
}

/// One draft of a new entry for a day and one for every saved entry, the newest day first.
extension Array where Element == DiaryDraft {
    public func draft(for day: String) -> DiaryDraft? {
        first { $0.entry == nil && $0.day == day }
    }

    public func draft(entry id: Int) -> DiaryDraft? {
        first { $0.entry == id }
    }

    /// Puts the draft in the place of the older one; an empty new entry only takes the older away.
    public mutating func keep(_ draft: DiaryDraft) {
        drop(draft)
        if draft.entry != nil || !draft.isEmpty { append(draft) }
        sort { $0.day > $1.day }
    }

    /// Takes away the draft that stands in the place of this one.
    public mutating func drop(_ draft: DiaryDraft) {
        if let id = draft.entry { drop(entry: id) } else { removeAll { $0.entry == nil && $0.day == draft.day } }
    }

    public mutating func drop(entry id: Int) {
        removeAll { $0.entry == id }
    }
}

/// The changes of a saved task that were not sent yet, as the fields the server takes.
public struct TaskEdit: Codable, Equatable, Sendable {
    public var id: Int
    /// The version of the task when the change was begun.
    public var stamp: String?
    public var changes: Data

    public init(id: Int, stamp: String?, changes: Data) {
        self.id = id
        self.stamp = stamp
        self.changes = changes
    }
}

/// The rows a list hides because of a change made on the phone, until the list comes without them.
public struct HiddenRows: Equatable, Sendable {
    /// The version of the data that has the change; none while the server has not answered.
    private var marks: [Int: Int?] = [:]

    public init() {}

    public func contains(_ id: Int) -> Bool {
        marks.keys.contains(id)
    }

    public mutating func hide(_ id: Int) {
        marks.updateValue(nil, forKey: id)
    }

    /// The server took the change.
    public mutating func confirm(_ id: Int, version: Int) {
        marks.updateValue(version, forKey: id)
    }

    /// The change did not get through.
    public mutating func show(_ id: Int) {
        marks.removeValue(forKey: id)
    }

    /// A list that was asked for at this version has come.
    public mutating func fresh(_ version: Int) {
        marks = marks.filter { row in
            guard let since = row.value else { return true }
            return since > version
        }
    }
}

/// A project that went to the server and got no clear answer: all that was tried until one comes.
public struct ProjectSent: Codable, Equatable, Sendable {
    /// Every title it was sent under.
    public var titles: [String]
    /// The projects there were before.
    public var known: Set<Int>
    /// The list was read after that and did not have it: the person was told and may send again.
    public var looked = false
    /// The last request for a new one, to the letter.
    public var fields: JSON?
    /// That request was refused, but an earlier one may have got through.
    public var refused = false
    /// The form as it was at every try: a field that differs from any of them was typed by the person.
    public var forms: [ProjectForm]
    /// The project, once the server has named it: from then on it is only changed.
    public var made: Int?

    public init(titles: [String] = [], known: Set<Int> = [], fields: JSON? = nil, forms: [ProjectForm] = [], made: Int? = nil) {
        self.titles = titles
        self.known = known
        self.fields = fields
        self.forms = forms
        self.made = made
    }

    /// The same request may be sent again.
    public var hasKey: Bool { fields?["client_id"].string != nil }

    /// One more try, with the memory of the ones before.
    public static func trying(_ fields: JSON, _ form: ProjectForm, known: Set<Int>, after old: ProjectSent?) -> ProjectSent {
        ProjectSent(titles: (old?.titles ?? []) + [fields["title"].string ?? form.title], known: old?.known ?? known, fields: fields, forms: (old?.forms ?? []) + [form])
    }

    /// What is still unclear after a refusal. `before`: what was unclear when the refused request went out.
    public static func left(_ refusal: Refusal, before: ProjectSent?) -> ProjectSent? {
        // Undone: there is no such project. Over a limit: the server has looked for the key by then.
        if refusal.used == .undone || refusal.code.hasPrefix("limit_") { return nil }
        // The other fields are read before the key: this says nothing of an earlier try.
        var left = before
        left?.refused = true
        return left
    }

    /// The project that came out of it.
    public func twin(in list: [ProjectInfo]) -> ProjectInfo? {
        let titles = Set(titles.map(\.trimmed))
        return list.first { titles.contains($0.title.trimmed) && !known.contains($0.id) }
    }

    /// The changes that make the project what the form says; what others changed meanwhile stays.
    public func changes(to form: ProjectForm, over now: ProjectForm) -> JSON {
        let wanted = forms.isEmpty ? form : forms.reduce(now) { form.rebased(from: $1, onto: $0) }
        return wanted.changes(from: now)
    }
}

/// The form of a project that was not sent yet: a new one, or the changes of a saved one.
public struct ProjectDraft: Codable, Equatable, Sendable {
    /// None for a new project.
    public var id: Int?
    /// The project when the change was begun.
    public var before: ProjectForm
    public var form: ProjectForm
    /// It was sent already, and the answer never came.
    public var sent: ProjectSent?
    /// The key of a new project: one for all the tries, until it is made.
    public var key: String?

    public init(id: Int?, before: ProjectForm, form: ProjectForm, sent: ProjectSent? = nil, key: String? = nil) {
        self.sent = sent
        self.key = key
        self.id = id
        self.before = before
        self.form = form
    }
}

/// A new task that was typed and not sent yet.
public struct TaskDraft: Codable, Equatable, Sendable {
    public var text: String
    public var today: Bool
    public var area: String?
    /// The day it was begun: "tomorrow" in the text counts from it.
    public var day: String
    /// The project it goes into; a draft of an older version has none.
    public var project: Int?
    public var projectTitle: String?

    public init(text: String, today: Bool, area: String?, day: String, project: Int? = nil, projectTitle: String? = nil) {
        self.text = text
        self.today = today
        self.area = area
        self.day = day
        self.project = project
        self.projectTitle = projectTitle
    }

    public var isEmpty: Bool { blank(text) }
}
