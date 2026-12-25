import XCTest
@testable import DashKit

private func json(_ text: String) -> JSON {
    (try? JSON(data: Data(text.utf8))) ?? .null
}

private func card(_ text: String) -> BoardCard {
    BoardCard(json(text), byFolder: true)!
}

final class BoardTests: XCTestCase {
    private var full: ServerFeatures { ServerFeatures(overview: json(#"{"counts":{"open":1},"claude_queue":{"open":2,"analysis":0,"backlog":0}}"#)) }
    private var old: ServerFeatures { ServerFeatures(overview: json(#"{"counts":{"open":1},"claude_queue":{"open":2}}"#)) }

    func testFeatures() {
        XCTAssertTrue(full.claudeStages)
        XCTAssertTrue(old.claude)
        XCTAssertFalse(old.claudeStages)
        XCTAssertFalse(ServerFeatures(overview: json(#"{"counts":{}}"#)).claude)
        // Not known yet: the list will tell.
        XCTAssertEqual(ServerFeatures(overview: .null), ServerFeatures())
    }

    func testColumnsOfAQueue() {
        XCTAssertEqual(BoardColumn.of(.me, full), [.inbox, .someday, .todo, .doing, .waiting, .done])
        XCTAssertEqual(BoardColumn.of(.claude, full), BoardColumn.allCases)
        XCTAssertEqual(BoardColumn.of(.claude, old), [.inbox, .todo, .doing, .waiting, .done])
        XCTAssertEqual(BoardColumn.of(.all, old), [.inbox, .someday, .todo, .doing, .waiting, .done])
    }

    func testLanes() {
        let cards = [
            card(#"{"id":1,"status":"todo","priority":3}"#),
            card(#"{"id":2,"status":"todo","priority":3,"due":"2026-03-09"}"#),
            card(#"{"id":3,"status":"todo","priority":1}"#),
            card(#"{"id":4,"status":"cancelled","closed_at":"2026-03-01T10:00:00.000Z"}"#),
            card(#"{"id":5,"status":"done","closed_at":"2026-03-02T10:00:00.000Z"}"#),
            card(#"{"id":6,"status":"something new"}"#),
            card(#"{"id":1,"status":"done","closed_at":"2026-03-03T10:00:00.000Z"}"#),
        ]
        let lanes = Board.lanes(cards, queue: .me, features: old, filter: .all, moves: BoardMoves())
        func ids(_ column: BoardColumn) -> [Int]? { lanes.first { $0.column == column }?.cards.map(\.id) }
        XCTAssertEqual(ids(.todo), [3, 2, 1])
        XCTAssertEqual(ids(.done), [5, 4])
        XCTAssertEqual(ids(.inbox), [6])
        XCTAssertEqual(ids(.doing), [])
        XCTAssertNil(ids(.analysis))
    }

    func testAColumnTheServerDidNotAnnounceShowsItsCards() {
        let lanes = Board.lanes([card(#"{"id":1,"queue":"claude","status":"analysis"}"#)], queue: .claude, features: old, filter: .all, moves: BoardMoves())
        XCTAssertEqual(lanes.map(\.column), [.inbox, .todo, .doing, .analysis, .waiting, .done])
    }

    func testMoves() {
        let task = card(#"{"id":7,"status":"todo"}"#)
        var moves = BoardMoves()
        moves.start(7, to: .doing)
        XCTAssertTrue(moves.isBusy(7))
        XCTAssertEqual(moves.column(of: task), .doing)
        // A list asked for before the answer may still have the old column.
        moves.fresh(9, [7])
        XCTAssertEqual(moves.column(of: task), .doing)
        moves.confirm(7, version: 3)
        XCTAssertFalse(moves.isBusy(7))
        moves.fresh(2, [7])
        XCTAssertEqual(moves.column(of: task), .doing)
        moves.fresh(3, [7])
        XCTAssertEqual(moves.column(of: task), .todo)
        moves.start(7, to: .waiting)
        moves.drop(7)
        XCTAssertEqual(moves.column(of: task), .todo)
        XCTAssertFalse(moves.isBusy(7))
    }

    func testTheNextMoveStartsFromTheAnswer() {
        let task = card(#"{"id":7,"status":"todo","updated_at":"a"}"#)
        var moves = BoardMoves()
        moves.start(7, to: .waiting)
        moves.confirm(7, version: 1, card: card(#"{"id":7,"status":"waiting","updated_at":"b","waiting_on":"Laiško"}"#))
        let lanes = Board.lanes([task], queue: .me, features: full, filter: .all, moves: moves)
        let moved = lanes.first { $0.column == .waiting }?.cards.first
        XCTAssertEqual(moved?.waitingOn, "Laiško")
        XCTAssertEqual(moved.map { TaskCalls.move($0, .object(["status": .string("todo")])).body },
                       .object(["to": .string("todo"), "from": .string("waiting"), "updated_at": .string("b")]))
        moves.fresh(1, [7])
        XCTAssertEqual(moves.latest(task), task)
    }

    func testBoardOutOfTheLists() {
        let lists = BoardData(open: json(#"{"items":[{"id":1,"status":"todo"}]}"#), closed: json(#"{"total":3,"items":[{"id":2,"status":"done"}]}"#))
        XCTAssertEqual(lists.cards.count, 2)
        XCTAssertEqual(lists.hidden, [.done: 2])
        XCTAssertEqual(ProjectFilter.name("sodas").fitting(.current), .all)
        XCTAssertEqual(ProjectFilter.name("sodas").fitting(old), .name("sodas"))
        XCTAssertEqual(ProjectFilter.project(1).fitting(.current), .project(1))
    }

    func testTheMainOnesOfTodayStandFirst() {
        let cards = [card(#"{"id":1,"status":"todo","priority":1}"#), card(#"{"id":2,"status":"todo","priority":3,"in_focus":true}"#)]
        let lanes = Board.lanes(cards, queue: .me, features: full, filter: .all, moves: BoardMoves())
        XCTAssertEqual(lanes.first { $0.column == .todo }?.cards.map(\.id), [2, 1])
    }

    func testAFailedSecondMoveKeepsTheFirst() {
        let task = card(#"{"id":7,"status":"todo"}"#)
        var moves = BoardMoves()
        moves.start(7, to: .waiting)
        moves.confirm(7, version: 1, card: card(#"{"id":7,"status":"waiting","updated_at":"b"}"#))
        moves.start(7, to: .doing)
        XCTAssertEqual(moves.column(of: task), .doing)
        moves.drop(7)
        XCTAssertEqual(moves.column(of: task), .waiting)
        XCTAssertEqual(moves.latest(task).json["updated_at"].string, "b")
    }

    func testAListSaysNothingOfTheCardsItDoesNotHave() {
        let task = card(#"{"id":7,"queue":"claude","status":"todo"}"#)
        var moves = BoardMoves()
        moves.start(7, to: .doing)
        moves.confirm(7, version: 1, card: card(#"{"id":7,"queue":"claude","status":"doing"}"#))
        moves.fresh(5, [1, 2])
        XCTAssertEqual(moves.column(of: task), .doing)
        XCTAssertEqual(moves.missing(from: [], .claude).map(\.id), [7])
        XCTAssertEqual(moves.missing(from: [], .me), [])
        XCTAssertEqual(moves.missing(from: [task], .all), [])
        moves.fresh(5, [7])
        XCTAssertEqual(moves.missing(from: [], .all), [])
    }

    func testACardWaitsWhileItsMoveIsTakenBack() {
        let task = card(#"{"id":7,"status":"todo"}"#)
        var moves = BoardMoves()
        moves.start(7, to: .doing)
        moves.confirm(7, version: 1)
        moves.hold([7])
        XCTAssertTrue(moves.isBusy(7))
        moves.release([7], undone: false)
        XCTAssertFalse(moves.isBusy(7))
        XCTAssertEqual(moves.column(of: task), .doing)
        moves.hold([7])
        moves.release([7], undone: true)
        XCTAssertEqual(moves.column(of: task), .todo)
    }

    func testTooLongWordsAreNotCut() {
        XCTAssertNil(Board.problem(.waiting, String(repeating: "a", count: 500)))
        XCTAssertNotNil(Board.problem(.waiting, String(repeating: "a", count: 501)))
        XCTAssertNil(Board.problem(.done, String(repeating: "a", count: 501)))
        var form = ProjectForm(kinds: true)
        form.title = "Sodas"
        form.aliases = (1...20).map { "sodas\($0)" }.joined(separator: "\n")
        XCTAssertNil(form.problem())
        form.aliases += "\nSODAS1"
        XCTAssertNil(form.problem())
        form.aliases += "\nsodas21"
        XCTAssertNotNil(form.problem())
        form.aliases = String(repeating: "a", count: 501)
        XCTAssertNotNil(form.problem())
        form.aliases = ""
        form.notes = String(repeating: "a", count: 20001)
        XCTAssertNotNil(form.problem())
    }

    func testADraftOfAProjectTakesOnlyWhatWasTyped() throws {
        var before = ProjectForm()
        before.title = "Sodas"
        before.notes = "Seni"
        var typed = before
        typed.title = "Sodas ir tvora"
        let draft = try JSONDecoder().decode(ProjectDraft.self, from: JSONEncoder().encode(ProjectDraft(id: 5, before: before, form: typed)))
        var now = before
        now.notes = "Nauji"
        let form = draft.form.rebased(from: draft.before, onto: now)
        XCTAssertEqual(form.title, "Sodas ir tvora")
        XCTAssertEqual(form.changes(from: now), .object(["title": .string("Sodas ir tvora")]))
    }

    func testAMovedCardStandsFirstAmongTheDone() {
        var moves = BoardMoves()
        moves.start(1, to: .done)
        let cards = [card(#"{"id":1,"status":"todo"}"#), card(#"{"id":2,"status":"done","closed_at":"2026-03-02T10:00:00.000Z"}"#)]
        let lanes = Board.lanes(cards, queue: .me, features: full, filter: .all, moves: moves)
        XCTAssertEqual(lanes.last?.cards.map(\.id), [1, 2])
    }

    func testSteps() {
        let mine = card(#"{"id":1,"status":"todo"}"#)
        let claude = card(#"{"id":2,"queue":"claude","status":"todo"}"#)
        XCTAssertEqual(Board.step(mine, from: .todo, to: .todo, full), .nothing)
        XCTAssertEqual(Board.step(mine, from: .todo, to: .doing, full), .send(.object(["status": .string("doing")])))
        XCTAssertEqual(Board.step(mine, from: .todo, to: .waiting, full), .ask)
        XCTAssertEqual(Board.step(mine, from: .todo, to: .done, full), .ask)
        XCTAssertEqual(Board.step(claude, from: .todo, to: .analysis, full), .send(.object(["status": .string("analysis")])))
        guard case .refused = Board.step(mine, from: .todo, to: .analysis, full) else { return XCTFail("analysis is only for Claude") }
        guard case .refused = Board.step(claude, from: .todo, to: .someday, old) else { return XCTFail("the old server has no ideas of Claude") }
        XCTAssertEqual(Board.targets(claude, from: .todo, old), [.inbox, .doing, .waiting, .done])
    }

    func testAnswers() {
        XCTAssertNil(Board.answer(.waiting, "  "))
        XCTAssertEqual(Board.answer(.waiting, " Laiško "), .object(["status": .string("waiting"), "waiting_on": .string("Laiško")]))
        XCTAssertEqual(Board.answer(.done, " "), .object(["status": .string("done")]))
        XCTAssertEqual(Board.answer(.done, "Veikia"), .object(["status": .string("done"), "result": .string("Veikia")]))
        XCTAssertEqual(Board.answer(.waiting, String(repeating: "😀", count: 300))?["waiting_on"].string?.utf16.count, 500)
    }

    func testACardOfClaude() {
        let task = card(#"{"id":2,"queue":"claude","board_id":"T-12","folder":"X:\\code\\garden\\","session_id":"0123456789ab","remote_control_url":"https://example.org/s/1","waits_owner":true}"#)
        XCTAssertEqual(task.number, "T-12")
        XCTAssertEqual(task.projectName, "garden")
        XCTAssertEqual(task.sessionName, "01234567")
        XCTAssertEqual(task.session?.host, "example.org")
        XCTAssertTrue(task.waitsOwner)
        XCTAssertNil(card(#"{"id":2,"queue":"claude","remote_control_url":"javascript:alert(1)"}"#).session)
        XCTAssertNil(card(#"{"id":2,"remote_control_url":"https://example.org"}"#).session)
        XCTAssertEqual(card(#"{"id":2,"queue":"claude","folder":"X:\\a","project_name":"Sodas","project":"Tvora"}"#).projectName, "Tvora")
        XCTAssertEqual(BoardCard.id(ofTicket: task.ticket), 2)
        XCTAssertNil(BoardCard.id(ofTicket: "2"))
    }

    func testFilter() {
        let linked = card(#"{"id":1,"status":"todo","project_id":5,"project":"Tvora"}"#)
        let named = card(#"{"id":2,"queue":"claude","status":"todo","project_name":"Sodas"}"#)
        let bare = card(#"{"id":3,"status":"done"}"#)
        XCTAssertTrue(ProjectFilter.all.takes(bare))
        XCTAssertTrue(ProjectFilter.project(5).takes(linked))
        XCTAssertFalse(ProjectFilter.project(5).takes(named))
        XCTAssertTrue(ProjectFilter(saved: "n:SODAS").takes(named))
        XCTAssertTrue(ProjectFilter.none.takes(bare))
        XCTAssertFalse(ProjectFilter.none.takes(linked))
        for filter in [ProjectFilter.all, .none, .project(5), .name("sodas")] { XCTAssertEqual(ProjectFilter(saved: filter.saved), filter) }
        XCTAssertEqual(ProjectFilter(saved: "p:x"), .all)

        let projects = ProjectInfo.list(json(#"{"items":[{"id":5,"title":"Tvora","status":"active"},{"id":6,"title":"Stogas","status":"plan"},{"id":7,"title":"Senas","status":"done"}]}"#))
        let options = ProjectFilter.options([linked, named, bare], projects: projects, chosen: .all)
        XCTAssertEqual(options.map(\.title), ["Sodas", "Tvora", "Stogas", "Be projekto"])
        XCTAssertEqual(options.map(\.count), [1, 1, 0, 0])
        // The chosen one never drops out of the menu.
        XCTAssertTrue(ProjectFilter.options([], projects: projects, chosen: .project(7)).contains { $0.title == "Senas" })
        XCTAssertTrue(ProjectFilter.options([], projects: [], chosen: .project(9)).contains { $0.filter == .project(9) })
    }
}

final class ProjectsAPITests: XCTestCase {
    func testCalls() throws {
        XCTAssertNil(TaskCalls.open(.me).query["queue"])
        XCTAssertEqual(TaskCalls.open(.claude, project: 5).query, ["view": "all", "limit": "200", "queue": "claude", "project": "5"])
        XCTAssertEqual(TaskCalls.closed(.all).query["view"], "archive")
        XCTAssertEqual(TaskCalls.link(task: 3, project: nil).body, .object(["project": .null]))
        let body = try JSONEncoder().encode(TaskCalls.link(task: 3, project: 12).body)
        XCTAssertEqual(String(decoding: body, as: UTF8.self), #"{"project":12}"#)
    }

    func testBoardCalls() {
        XCTAssertEqual(TaskCalls.board(.all, project: 0).query, ["scope": "all", "done_limit": "50", "project": "0"])
        let closed = BoardCard(json(#"{"id":4,"status":"cancelled"}"#))!
        let call = TaskCalls.move(closed, .object(["status": .string("doing"), "pause_id": .number(9)]))
        XCTAssertEqual(call.path, "/api/tasks/4/move")
        XCTAssertEqual(call.body, .object(["to": .string("doing"), "from": .string("cancelled"), "pause_id": .number(9)]))
        XCTAssertEqual(TaskCalls.link(tasks: [1, 2], project: 7).body, .object(["ids": .array([.number(1), .number(2)]), "project": .number(7)]))
        XCTAssertEqual(TaskCalls.link(tasks: [1], project: nil).body, .object(["ids": .array([.number(1)]), "project": .null]))
    }

    func testJSONGoesThereAndBack() throws {
        let value = json(#"{"a":[1,2.5,null,true,"x"],"b":{"c":-3}}"#)
        XCTAssertEqual(try JSON(data: JSONEncoder().encode(value)), value)
    }

    func testPages() {
        var pages = Pages()
        XCTAssertEqual(pages.add(json(#"{"total":3,"items":[{"id":1},{"id":2}],"more":true,"next_offset":2}"#)), 2)
        XCTAssertNil(pages.add(json(#"{"total":3,"items":[{"id":2},{"id":3}]}"#)))
        XCTAssertEqual(pages.joined["items"].array.compactMap { $0["id"].int }, [1, 2, 3])
        XCTAssertFalse(pages.joined["more"].bool)
        // An offset that does not grow would go round for ever.
        var stuck = Pages()
        XCTAssertNil(stuck.add(json(#"{"items":[{"id":1}],"more":true,"next_offset":0}"#)))
        XCTAssertTrue(stuck.joined["more"].bool)
    }

    func testProject() {
        let project = ProjectInfo(json(#"{"id":5,"title":"Tvora","status":"active","area":"home","done_count":2,"total_count":5,"due":"2026-05-01","next_step":{"id":9,"title":"Nupirkti lentų"}}"#))
        XCTAssertEqual(project?.status, .active)
        XCTAssertEqual(project?.done, 2)
        XCTAssertEqual(project?.nextStep, "Nupirkti lentų")
        XCTAssertEqual(ProjectInfo(json(#"{"id":5,"status":"later"}"#))?.status, .plan)
        XCTAssertNil(ProjectInfo(.null))
    }

    func testFormOfANewProject() {
        var form = ProjectForm()
        XCTAssertNotNil(form.problem())
        form.title = " Tvora "
        XCTAssertNil(form.problem())
        XCTAssertEqual(form.created(), .object(["title": .string("Tvora"), "status": .string("plan"), "source": .string("manual")]))
        form.area = "home"
        form.due = "2026-05-01"
        XCTAssertEqual(form.created()["area"].string, "home")
        XCTAssertEqual(form.created()["due"].string, "2026-05-01")
    }

    func testFormSendsOnlyChanges() {
        let old = ProjectForm(ProjectInfo(json(#"{"id":5,"title":"Tvora","status":"active","area":"home","why":"Vėjas"}"#))!)
        XCTAssertEqual(old.changes(from: old), .object([:]))
        var form = old
        form.why = ""
        form.priority = 1
        XCTAssertEqual(form.changes(from: old), .object(["why": .null, "priority": .number(1)]))
        form = old
        form.status = .cancelled
        XCTAssertNotNil(form.problem(from: old))
        form.reason = "Nereikia"
        XCTAssertNil(form.problem(from: old))
        XCTAssertEqual(form.changes(from: old), .object(["status": .string("cancelled"), "reason": .string("Nereikia")]))
        XCTAssertFalse(ProjectForm.choices(from: .done).contains(.cancelled))
        XCTAssertTrue(ProjectForm.choices(from: .done).contains(.active))
    }

    func testKindsAndAliases() {
        var form = ProjectForm(kinds: true)
        form.title = "Sodas"
        form.kind = .program
        form.status = .active
        form.aliases = " sodas \n\nX:\\code\\garden\nSODAS"
        XCTAssertEqual(form.created()["kind"].string, "program")
        XCTAssertEqual(form.created()["aliases"], .array([.string("sodas"), .string("X:\\code\\garden")]))
        let saved = ProjectForm(ProjectInfo(json(#"{"id":5,"title":"Sodas","kind":"program","status":"active","aliases":["sodas"]}"#))!)
        XCTAssertEqual(saved.changes(from: saved), .object([:]))
        var bare = saved
        bare.aliases = ""
        XCTAssertEqual(bare.changes(from: saved), .object(["aliases": .array([])]))
        // An older server takes neither word.
        var plain = ProjectForm(kinds: false)
        plain.title = "Sodas"
        plain.aliases = "sodas"
        XCTAssertTrue(plain.created()["kind"].isNull)
        XCTAssertTrue(plain.created()["aliases"].isNull)
    }

    func testRefusal() {
        let answer = json(#"{"ok":false,"error":{"code":"limit_doing","message":"…","details":{"limit":2,"items":[{"id":4,"title":"Tvora"},{"title":"be numerio"}]}}}"#)
        let refusal = Refusal(status: 409, answer: answer)
        XCTAssertEqual(refusal?.limit, 2)
        XCTAssertEqual(refusal?.choices.map(\.id), [4])
        XCTAssertTrue(refusal?.text.contains("2") == true)
        XCTAssertNil(Refusal(status: 500, answer: json(#"{"error":"boom"}"#)))
        XCTAssertTrue(Refusal(status: 400, answer: json(#"{"error":{"code":"validation","field":"due"}}"#))?.text.contains("Terminas") == true)
    }

    func testDraftOfAnOlderVersionOpens() throws {
        let draft = try JSONDecoder().decode(TaskDraft.self, from: Data(#"{"text":"Lentos","today":false,"day":"2026-03-09"}"#.utf8))
        XCTAssertNil(draft.project)
    }
}
