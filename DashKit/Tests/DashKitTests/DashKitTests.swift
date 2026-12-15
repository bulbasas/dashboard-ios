import XCTest
@testable import DashKit

final class JSONTests: XCTestCase {
    func testReadsLeniently() throws {
        let json = try JSON(data: Data(#"{"ok":true,"n":"12.5","i":3,"list":[{"t":"a"},null],"none":null,"empty":""}"#.utf8))
        XCTAssertTrue(json["ok"].bool)
        XCTAssertEqual(json["n"].double, 12.5)
        XCTAssertEqual(json["i"].int, 3)
        XCTAssertEqual(json["i"].double, 3)
        XCTAssertNil(json["i"].string)
        XCTAssertEqual(json["list"][0]["t"].string, "a")
        XCTAssertTrue(json["list"][1].isNull)
        XCTAssertTrue(json["list"][7]["x"]["y"].isNull)
        XCTAssertTrue(json["none"].isNull)
        XCTAssertNil(json["empty"].string)
        XCTAssertNil(json["missing"].int)
        XCTAssertFalse(json["i"].bool)
        XCTAssertEqual(json["list"].array.count, 2)
    }

    func testTopLevelArrayAndBrokenData() throws {
        XCTAssertEqual(try JSON(data: Data("[1,2]".utf8)).array.count, 2)
        XCTAssertThrowsError(try JSON(data: Data("<html>".utf8)))
    }
}

final class DayTests: XCTestCase {
    let zone = TimeZone(identifier: "Europe/Vilnius")!

    func testShift() {
        XCTAssertEqual(Day.shifted("2026-03-01", by: -1, in: zone), "2026-02-28")
        XCTAssertEqual(Day.shifted("2026-12-31", by: 1, in: zone), "2027-01-01")
        // The night the clock changes.
        XCTAssertEqual(Day.shifted("2026-03-28", by: 1, in: zone), "2026-03-29")
        XCTAssertEqual(Day.shifted("2026-03-29", by: 1, in: zone), "2026-03-30")
    }

    func testParse() {
        XCTAssertNil(Day.date("2026-02-31", in: zone))
        XCTAssertNil(Day.date("yesterday", in: zone))
        XCTAssertEqual(Day.date("2026-05-17T10:00:00Z", in: zone).map { Day.string($0, in: zone) }, "2026-05-17")
    }

    func testTodayFollowsTheZone() {
        let late = Date(timeIntervalSince1970: 1_767_222_000) // 2025-12-31 23:00 UTC
        XCTAssertEqual(Day.today(in: zone, now: late), "2026-01-01")
        XCTAssertEqual(Day.today(in: TimeZone(identifier: "UTC")!, now: late), "2025-12-31")
    }
}

final class ShownDayTests: XCTestCase {
    private let evening = Date(timeIntervalSince1970: 1_767_200_000)

    func testTodayFollowsTheClock() {
        var shown = ShownDay(today: "2026-03-09", now: evening)
        shown.turn(today: "2026-03-10")
        XCTAssertEqual(shown.day, "2026-03-10")
        shown.leave(now: evening)
        shown.back(today: "2026-03-11", now: evening.addingTimeInterval(60))
        XCTAssertEqual(shown.day, "2026-03-11")
    }

    func testChosenDayStaysForAShortWhile() {
        var shown = ShownDay(today: "2026-03-09", now: evening)
        shown.choose("2026-03-02", today: "2026-03-09", now: evening)
        shown.leave(now: evening)
        shown.back(today: "2026-03-10", now: evening.addingTimeInterval(1800))
        XCTAssertEqual(shown.day, "2026-03-02")
        shown.turn(today: "2026-03-11")
        XCTAssertEqual(shown.day, "2026-03-02")
        shown.leave(now: evening)
        shown.back(today: "2026-03-11", now: evening.addingTimeInterval(ShownDay.longAway))
        XCTAssertEqual(shown.day, "2026-03-11")
    }

    func testWhatHoldsTheDay() {
        var shown = ShownDay(today: "2026-03-09", now: evening)
        let morning = evening.addingTimeInterval(8 * 3600)
        shown.follow(today: "2026-03-10", now: morning, returning: true, writing: true, ticked: false)
        XCTAssertEqual(shown.day, "2026-03-09")
        shown.follow(today: "2026-03-10", now: evening.addingTimeInterval(60), returning: true, writing: false, ticked: true)
        XCTAssertEqual(shown.day, "2026-03-09")
        shown.follow(today: "2026-03-10", now: morning, returning: false, writing: false, ticked: true)
        XCTAssertEqual(shown.day, "2026-03-09")
        shown.follow(today: "2026-03-10", now: morning, returning: true, writing: false, ticked: true)
        XCTAssertEqual(shown.day, "2026-03-10")
    }

    func testNextEntryAfterASavedOneGoesToToday() {
        var shown = ShownDay(today: "2026-03-09", now: evening)
        // Saved with ticked pictures after midnight; the ticks are gone, the next entry is begun.
        shown.follow(today: "2026-03-10", now: evening, returning: false, writing: false, ticked: false)
        XCTAssertEqual(shown.day, "2026-03-10")
    }

    func testYesterdayChosenAfterMidnightIsNotToday() {
        var shown = ShownDay(today: "2026-03-09", now: evening)
        // The screen has not noticed the midnight yet, and the owner taps the day that just ended.
        shown.choose("2026-03-09", today: "2026-03-10", now: evening)
        shown.turn(today: "2026-03-10")
        XCTAssertEqual(shown.day, "2026-03-09")
    }
}

final class DraftTests: XCTestCase {
    private func draft(_ day: String, _ text: String) -> DiaryDraft {
        var draft = DiaryDraft(day: day, clientID: "id-" + day)
        draft.text = text
        return draft
    }

    func testOneDraftForADay() {
        var drafts = [DiaryDraft]()
        drafts.keep(draft("2026-03-08", "Ežeras"))
        drafts.keep(draft("2026-03-09", "Miškas"))
        drafts.keep(draft("2026-03-08", "Ežeras ir pirtis"))
        XCTAssertEqual(drafts.map(\.day), ["2026-03-09", "2026-03-08"])
        XCTAssertEqual(drafts.draft(for: "2026-03-08")?.text, "Ežeras ir pirtis")
        XCTAssertNil(drafts.draft(for: "2026-03-07"))
        drafts.keep(draft("2026-03-09", " \n"))
        XCTAssertEqual(drafts.map(\.day), ["2026-03-08"])
        drafts.drop(draft("2026-03-08", ""))
        XCTAssertTrue(drafts.isEmpty)
    }

    func testChangesOfASavedEntryStandApart() {
        var drafts = [DiaryDraft]()
        drafts.keep(draft("2026-03-08", "Ežeras"))
        var change = DiaryDraft(day: "2026-03-08", clientID: "x", entry: 7, stamp: "v1")
        drafts.keep(change)
        XCTAssertEqual(drafts.count, 2)
        XCTAssertEqual(drafts.draft(for: "2026-03-08")?.text, "Ežeras")
        change.text = "Pirtis"
        drafts.keep(change)
        XCTAssertEqual(drafts.draft(entry: 7)?.text, "Pirtis")
        XCTAssertEqual(drafts.draft(entry: 7)?.stamp, "v1")
        drafts.drop(draft("2026-03-08", ""))
        XCTAssertEqual(drafts.map(\.entry), [7])
        drafts.drop(entry: 7)
        XCTAssertTrue(drafts.isEmpty)
    }

    func testDraftStep() {
        XCTAssertEqual(DraftStep.next(opened: true, finished: false, changed: true), .keep)
        XCTAssertEqual(DraftStep.next(opened: true, finished: false, changed: false), .drop)
        XCTAssertEqual(DraftStep.next(opened: true, finished: true, changed: true), .wait)
        // The question about another version is still open: the old draft must stay.
        XCTAssertEqual(DraftStep.next(opened: false, finished: false, changed: false), .wait)
    }

    func testRepeatedEntry() throws {
        func answer(_ text: String) throws -> EntryAnswer { EntryAnswer(try JSON(data: Data(text.utf8))) }
        XCTAssertEqual(try answer(#"{"entry":{"id":5}}"#), .saved)
        XCTAssertEqual(try answer(#"{"repeated":true,"entry":{"id":5,"updated_at":"v1","deleted_at":null}}"#), .change(id: 5, stamp: "v1"))
        XCTAssertEqual(try answer(#"{"repeated":true,"entry":{"id":5,"updated_at":"v2","deleted_at":"2026-03-09T10:00:00Z"}}"#), .anew)
    }

    func testHiddenRowsWaitForAFreshList() {
        var hidden = HiddenRows()
        hidden.hide(1)
        // A list asked for before the answer may still have the row.
        hidden.fresh(9)
        XCTAssertTrue(hidden.contains(1))
        hidden.confirm(1, version: 3)
        hidden.fresh(2)
        XCTAssertTrue(hidden.contains(1))
        hidden.fresh(3)
        XCTAssertFalse(hidden.contains(1))
        hidden.hide(2)
        hidden.show(2)
        XCTAssertFalse(hidden.contains(2))
    }

    func testChangesOverATask() throws {
        let task = try JSON(data: Data(#"{"title":"A","due":"2026-03-09","priority":2}"#.utf8))
        let shown = task.merging(try JSON(data: Data(#"{"title":"B","due":null}"#.utf8)))
        XCTAssertEqual(shown["title"].string, "B")
        XCTAssertNil(shown["due"].string)
        XCTAssertEqual(shown["priority"].int, 2)
    }

    func testEmptyDraft() {
        var bare = draft("2026-03-09", "")
        bare.time = "08:30"
        bare.links = [.init(key: "food:1", title: "Maistas")]
        XCTAssertTrue(bare.isEmpty)
        bare.media = ["m:1"]
        XCTAssertFalse(bare.isEmpty)
        XCTAssertTrue(TaskDraft(text: "  ", today: true, area: "home", day: "2026-03-09").isEmpty)
    }

    func testSurvivesTheDisk() throws {
        var full = draft("2026-03-09", "Miškas")
        full.time = "08:30"
        full.rating = 4
        full.media = ["m:1", "p:a/b.jpg"]
        full.links = [.init(key: "food:1", title: "Maistas")]
        XCTAssertEqual(try JSONDecoder().decode([DiaryDraft].self, from: JSONEncoder().encode([full])), [full])
        let task = TaskDraft(text: "Nupirkti duonos rytoj", today: false, area: nil, day: "2026-03-09")
        XCTAssertEqual(try JSONDecoder().decode(TaskDraft.self, from: JSONEncoder().encode(task)), task)
    }
}

final class TextTests: XCTestCase {
    func testNumbers() {
        XCTAssertEqual(Fmt.hours(7.42), "7 h 25 min")
        XCTAssertEqual(Fmt.minutes(45), "45 min")
        XCTAssertEqual(Fmt.minutes(120), "2 h")
        XCTAssertEqual(Fmt.minutes(125), "2 h 05 min")
        XCTAssertEqual(Fmt.whole(12345.6), "12\u{00A0}346")
        XCTAssertEqual(Fmt.whole(999), "999")
        XCTAssertEqual(Fmt.whole(1_000_000), "1\u{00A0}000\u{00A0}000")
        XCTAssertEqual(Fmt.number(45.26, digits: 1), "45,3")
        XCTAssertEqual(Fmt.number(45.26, digits: 0), "45")
        XCTAssertEqual(Fmt.distance(meters: 5230), "5,2 km")
        XCTAssertEqual(Fmt.distance(meters: 800), "800 m")
    }

    func testBands() {
        XCTAssertEqual(RecoveryBand(score: 80), .great)
        XCTAssertEqual(RecoveryBand(score: 79), .good)
        XCTAssertEqual(RecoveryBand(score: 40), .medium)
        XCTAssertEqual(RecoveryBand(score: 39).name, "Žemas")
    }
}

final class SignInTests: XCTestCase {
    func testAddress() {
        XCTAssertEqual(ServerAddress.url(from: " Dash.Example.org ")?.absoluteString, "https://dash.example.org")
        XCTAssertEqual(ServerAddress.url(from: "https://dash.example.org:8443/login?next=/")?.absoluteString, "https://dash.example.org:8443")
        XCTAssertNil(ServerAddress.url(from: "http://dash.example.org"))
        XCTAssertNil(ServerAddress.url(from: ""))
        XCTAssertNil(ServerAddress.url(from: "dash"))
    }

    func testCookie() {
        let token = String(repeating: "ab12", count: 16)
        XCTAssertEqual(AuthCookie.token(fromSetCookie: "dash_auth=\(token); Path=/; HttpOnly; SameSite=lax"), token)
        XCTAssertEqual(AuthCookie.token(fromSetCookie: "other=1; Path=/, dash_auth=\(token); Path=/"), token)
        XCTAssertNil(AuthCookie.token(fromSetCookie: "dash_auth=; Max-Age=0"))
        XCTAssertNil(AuthCookie.token(fromSetCookie: "session=abc"))
    }

    func testForm() {
        XCTAssertEqual(String(decoding: FormBody.encode([("password", "a b&c=ž"), ("next", "/")]), as: UTF8.self), "password=a%20b%26c%3D%C5%BE&next=%2F")
    }
}

final class QuickParseTests: XCTestCase {
    private let zone = TimeZone(identifier: "Europe/Vilnius")!
    private let areas = ["home", "health", "finance", "it"]

    private func parse(_ text: String) -> QuickTask {
        // 2026-12-09 is a Wednesday.
        QuickParse.parse(text, areas: areas, today: "2026-12-09", in: zone)
    }

    func testMarks() {
        let task = parse("Paskambinti į banką rytoj 10:00 #fin !1 15min")
        XCTAssertEqual(task.title, "Paskambinti į banką")
        XCTAssertEqual(task.when, "2026-12-10")
        XCTAssertEqual(task.time, "10:00")
        XCTAssertEqual(task.area, "finance")
        XCTAssertEqual(task.priority, 1)
        XCTAssertEqual(task.estimate, 15)
    }

    func testDueAndWeekdays() {
        XCTAssertEqual(parse("Сдать отчёт до пятницы").due, "2026-12-11")
        XCTAssertEqual(parse("Сдать отчёт до пятницы").title, "Сдать отчёт")
        XCTAssertEqual(parse("Baseinas trečiadienį").when, "2026-12-16")
        XCTAssertEqual(parse("Gym +3 1h").when, "2026-12-12")
        XCTAssertEqual(parse("Gym +3 1h").estimate, 60)
    }

    func testLeavesTheRest() {
        // "#h" fits two areas, "iki" has no date after it, 40 minutes round to 30.
        let task = parse("Nueiti iki parduotuvės #h 40min 9:5")
        XCTAssertEqual(task.title, "Nueiti iki parduotuvės #h 9:5")
        XCTAssertNil(task.area)
        XCTAssertNil(task.due)
        XCTAssertEqual(task.estimate, 40)
        XCTAssertEqual(parse("Planas 1.5h").estimate, 90)
        XCTAssertEqual(parse("Vaistai 08:30").when, "2026-12-09")
    }
}
