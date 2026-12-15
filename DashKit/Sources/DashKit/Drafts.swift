import Foundation

private func blank(_ text: String) -> Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

/// A new diary entry that was typed and not sent yet.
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

    public init(day: String, clientID: String) {
        self.day = day
        self.clientID = clientID
    }

    /// Nothing worth keeping; the time and the ticked things of the day do not count.
    public var isEmpty: Bool {
        blank(title) && blank(text) && blank(tags) && blank(people) && blank(place) && rating == 0 && media.isEmpty
    }
}

/// One draft for a day, the newest day first.
extension Array where Element == DiaryDraft {
    public func draft(for day: String) -> DiaryDraft? {
        first { $0.day == day }
    }

    /// Puts the draft in the place of the older one of the same day; an empty one only takes the older away.
    public mutating func keep(_ draft: DiaryDraft) {
        drop(draft.day)
        if !draft.isEmpty { append(draft) }
        sort { $0.day > $1.day }
    }

    public mutating func drop(_ day: String) {
        removeAll { $0.day == day }
    }
}

/// A new task that was typed and not sent yet.
public struct TaskDraft: Codable, Equatable, Sendable {
    public var text: String
    public var today: Bool
    public var area: String?

    public init(text: String, today: Bool, area: String?) {
        self.text = text
        self.today = today
        self.area = area
    }

    public var isEmpty: Bool { blank(text) }
}
