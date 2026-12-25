import XCTest
@testable import DashKit

private func json(_ text: String) -> JSON {
    (try? JSON(data: Data(text.utf8))) ?? .null
}

/// The examples of docs/PROJECTS-API.md of the server, with every field they have. Names, folders and texts are made up: this repository is public.
private enum Example {
    static let project = #"""
    { "id": 7, "line": "P#7 garden · Aktyvus · 5/12", "title": "garden", "kind": "program", "status": "active",
      "area": "it", "area_name": "IT", "area_emoji": "🖥️", "priority": 3, "aliases": ["garden"], "folder": "X:\\garden",
      "open_count": 7, "done_count": 5, "total_count": 12, "me_open": 1, "claude_open": 6, "waits_owner_count": 2, "progress": 0.42,
      "next_step": { "id": 140, "title": "Nudažyti tvorą", "status": "doing", "queue": "claude", "board_id": "T-60" },
      "idle_days": 0, "created_at": "2026-12-25T08:00:00.000Z", "updated_at": "2026-12-25T08:00:00.000Z" }
    """#
    static let projects = #"{ "ok": true, "today": "2026-12-25", "active": { "used": 1, "max": 5 }, "idle_days": 14, "items": [ \#(project) ] }"#

    static let mine = #"""
    { "id": 12, "title": "Nupirkti lentų", "status": "waiting", "updated_at": "2026-12-25T08:00:00.000Z", "priority": 2, "project_id": 7, "project": "garden",
      "due": "2026-12-27", "days_to_due": 2, "due_flag": "soon", "waiting_on": "Laiško", "waiting_days": 1 }
    """#
    static let claude = #"""
    { "id": 140, "title": "Nudažyti tvorą", "status": "doing", "updated_at": "2026-12-25T08:00:00.000Z", "priority": 4, "project_id": 7, "project": "garden",
      "queue": "claude", "board_id": "T-60", "folder": "X:\\garden", "session_id": "0123456789ab", "remote_control_url": "https://example.org/s/1", "waits_owner": true }
    """#
    static let board = #"""
    { "ok": true, "today": "2026-12-25", "scope": "all", "project": \#(project), "limits": { "doing": { "used": 1, "max": 2 } },
      "columns": [
        { "key": "inbox", "title": "Gautieji", "queues": ["me", "claude"], "count": 0, "items": [] },
        { "key": "someday", "title": "Idėjos", "queues": ["me", "claude"], "count": 0, "items": [] },
        { "key": "todo", "title": "Daryti", "queues": ["me", "claude"], "count": 0, "items": [] },
        { "key": "doing", "title": "Daroma", "queues": ["me", "claude"], "count": 1, "items": [ \#(claude) ] },
        { "key": "analysis", "title": "Analizė", "queues": ["claude"], "count": 0, "items": [] },
        { "key": "waiting", "title": "Laukiama", "queues": ["me", "claude"], "requires": ["waiting_on"], "count": 1, "items": [ \#(mine) ] },
        { "key": "done", "title": "Atlikta", "queues": ["me", "claude"], "count": 70, "items": [
          { "id": 3, "title": "Senas darbas", "status": "cancelled", "updated_at": "2026-12-20T08:00:00.000Z", "priority": 3, "closed_at": "2026-12-20T08:00:00.000Z", "close_note": "Nereikia" } ] } ] }
    """#
    static let stale = #"{ "ok": false, "error": { "code": "stale", "message": "…", "details": { "item": \#(mine) } } }"#
}

final class ContractTests: XCTestCase {
    func testProjects() throws {
        let project = try XCTUnwrap(ProjectInfo.list(json(Example.projects)).first)
        XCTAssertEqual(project.kind, .program)
        XCTAssertEqual(project.status, .active)
        XCTAssertEqual(project.aliases, ["garden"])
        XCTAssertEqual([project.done, project.total, project.waitsOwner], [5, 12, 2])
        XCTAssertEqual(project.nextStep, "Nudažyti tvorą")
        XCTAssertEqual(ProjectForm(project).changes(from: ProjectForm(project)), .object([:]))
    }

    func testBoard() {
        let data = BoardData(board: json(Example.board))
        XCTAssertEqual(data.cards.map(\.id), [140, 12, 3])
        XCTAssertEqual(data.hidden, [.done: 69])
        let lanes = Board.lanes(data.cards, queue: .all, features: .current, filter: .project(7), moves: BoardMoves())
        // The columns stand as the server has them, the empty ones too.
        XCTAssertEqual(lanes.map(\.column.rawValue), json(Example.board)["columns"].array.compactMap { $0["key"].string })
        XCTAssertEqual(lanes.map(\.column.title), json(Example.board)["columns"].array.compactMap { $0["title"].string })
        XCTAssertEqual(data.cards[0].number, "T-60")
        XCTAssertTrue(data.cards[0].waitsOwner)
        XCTAssertFalse(data.cards[1].isClaude)
        XCTAssertTrue(data.cards[2].isCancelled)
    }

    /// Without a link a task of Claude is in no project here, whatever its folder is.
    func testAFolderIsNoProject() throws {
        let card = try XCTUnwrap(BoardCard(json(#"{"id":1,"status":"todo","queue":"claude","board_id":"T-1","folder":"X:\\garden"}"#)))
        XCTAssertNil(card.projectName)
        XCTAssertTrue(ProjectFilter.none.takes(card))
    }

    func testMove() throws {
        let card = try XCTUnwrap(BoardCard(json(Example.claude)))
        let words = try XCTUnwrap(Board.answer(.waiting, "Spalvos"))
        let call = TaskCalls.move(card, words)
        XCTAssertEqual(call.method, "POST")
        XCTAssertEqual(call.path, "/api/tasks/140/move")
        XCTAssertEqual(call.body, json(#"{ "to": "waiting", "from": "doing", "updated_at": "2026-12-25T08:00:00.000Z", "waiting_on": "Spalvos" }"#))
        // Something of what was seen goes always.
        let bare = try XCTUnwrap(BoardCard(json(#"{"id":1}"#)))
        XCTAssertEqual(TaskCalls.move(bare, .object(["status": .string("todo")])).body, json(#"{ "to": "todo", "from": "inbox" }"#))
    }

    func testMoveOutOfFocusStillChecksTheCard() throws {
        let card = try XCTUnwrap(BoardCard(json(Example.claude)))
        XCTAssertEqual(TaskCalls.moveOutOfFocus(card, .object(["status": .string("todo")])).body,
                       json(#"{ "status": "todo", "focus": false, "expect": { "status": "doing", "updated_at": "2026-12-25T08:00:00.000Z" } }"#))
    }

    func testStaleShowsTheCardAsItIs() throws {
        let refusal = try XCTUnwrap(Refusal(status: 409, answer: json(Example.stale)))
        let now = try XCTUnwrap(refusal.now)
        XCTAssertTrue(refusal.text.contains("Laukiama"))
        let old = try XCTUnwrap(BoardCard(json(#"{"id":12,"title":"Lentos","status":"todo","updated_at":"2026-12-24T08:00:00.000Z","project_id":7}"#)))
        var moves = BoardMoves()
        moves.start(12, to: .doing)
        moves.settle(now, version: 4)
        XCTAssertFalse(moves.isBusy(12))
        let lanes = Board.lanes([old], queue: .me, features: .current, filter: .project(7), moves: moves)
        XCTAssertEqual(lanes.first { $0.column == .waiting }?.cards.first?.title, "Nupirkti lentų")
        XCTAssertEqual(lanes.first { $0.column == .doing }?.cards, [])
        // The next move starts from it.
        XCTAssertEqual(TaskCalls.move(moves.latest(old), .object(["status": .string("doing")])).body?["from"].string, "waiting")
        moves.fresh(4, [12])
        XCTAssertEqual(moves.latest(old), old)
        let cancelled = Refusal(status: 409, answer: json(#"{"error":{"code":"stale","details":{"item":{"id":12,"status":"cancelled"}}}}"#))
        XCTAssertTrue(cancelled?.text.contains("atšaukta") == true)
    }

    func testACancelledCardDoesNotGoToTheDone() throws {
        let card = try XCTUnwrap(BoardCard(json(#"{"id":3,"status":"cancelled"}"#)))
        XCTAssertEqual(Board.step(card, from: card.column, to: .done, .current), .nothing)
        XCTAssertEqual(Board.targets(card, from: card.column, .current), [.inbox, .someday, .todo, .doing, .waiting])
        let claude = try XCTUnwrap(BoardCard(json(#"{"id":4,"status":"cancelled","queue":"claude","updated_at":"a"}"#)))
        XCTAssertEqual(Board.targets(claude, from: claude.column, .current), [.inbox, .someday, .todo, .doing, .analysis, .waiting])
        // Into an open column it goes as what it is.
        XCTAssertEqual(Board.step(claude, from: .done, to: .todo, .current), .send(.object(["status": .string("todo")])))
        XCTAssertEqual(TaskCalls.move(claude, .object(["status": .string("todo")])).body, json(#"{ "to": "todo", "from": "cancelled", "updated_at": "a" }"#))
        // Opened again, it can be done.
        var moves = BoardMoves()
        moves.start(3, to: .todo)
        moves.confirm(3, version: 1, card: BoardCard(json(#"{"id":3,"status":"todo"}"#)))
        XCTAssertEqual(Board.step(moves.latest(card), from: moves.column(of: card), to: .done, .current), .ask)
    }

    func testATaskCalledOffWhileTheResultIsTyped() throws {
        let cancelled = try XCTUnwrap(BoardCard(json(#"{"id":3,"status":"cancelled"}"#)))
        let done = try XCTUnwrap(BoardCard(json(#"{"id":3,"status":"done"}"#)))
        XCTAssertNotNil(Board.problem(.done, "Veikia", cancelled))
        XCTAssertNil(Board.problem(.done, "Veikia", done))
        XCTAssertNil(Board.problem(.waiting, "Laiško", cancelled))
    }

    func testTheProjectOfANewTask() {
        XCTAssertEqual(TaskCalls.projectOfNew(7, offered: 7), .number(7))
        XCTAssertEqual(TaskCalls.projectOfNew(nil, offered: 7), .null)
        XCTAssertNil(TaskCalls.projectOfNew(nil, offered: nil))
    }

    func testAClosedProjectStaysWithItsTask() {
        XCTAssertNil(TaskCalls.projectChange(from: 7, to: 7))
        XCTAssertNil(TaskCalls.projectChange(from: nil, to: nil))
        XCTAssertEqual(TaskCalls.projectChange(from: 7, to: nil), .null)
        XCTAssertEqual(TaskCalls.projectChange(from: 7, to: 8), .number(8))
        let list = ProjectInfo.list(json(#"{"items":[{"id":7,"status":"done"},{"id":8,"status":"active"},{"id":9,"status":"cancelled"}]}"#))
        XCTAssertEqual(ProjectInfo.choices(list, own: 7, picked: 7).map(\.id), [7, 8])
        XCTAssertEqual(ProjectInfo.choices(list, own: nil, picked: nil).map(\.id), [8])
    }

    func testANewProjectWithoutAnAnswer() throws {
        let sent = ProjectSent(title: "Sodas", known: [7])
        // One of the same title that was there before is another one.
        XCTAssertNil(sent.twin(in: ProjectInfo.list(json(#"{"items":[{"id":7,"title":"Sodas"},{"id":8,"title":"Tvora"}]}"#))))
        XCTAssertEqual(sent.twin(in: ProjectInfo.list(json(#"{"items":[{"id":7,"title":"Sodas"},{"id":9,"title":"Sodas"}]}"#)))?.id, 9)
        // It outlives a restart, and a draft from before it opens.
        let draft = ProjectDraft(id: nil, before: ProjectForm(), form: ProjectForm(), sent: sent)
        XCTAssertEqual(try JSONDecoder().decode(ProjectDraft.self, from: JSONEncoder().encode(draft)).sent, sent)
        var old = try JSON(data: JSONEncoder().encode(draft)).object
        old["sent"] = nil
        XCTAssertNil(try JSONDecoder().decode(ProjectDraft.self, from: JSONEncoder().encode(JSON.object(old))).sent)
    }

    func testATickOnAClosedTask() {
        XCTAssertTrue(TaskCalls.tickedNothing(json(#"{"ok":true,"completed":[],"warnings":["…"]}"#)))
        XCTAssertFalse(TaskCalls.tickedNothing(json(#"{"ok":true,"completed":[{"id":3}]}"#)))
        XCTAssertFalse(TaskCalls.tickedNothing(json(#"{"ok":true}"#)))
    }

    func testUndoThatCannotBe() {
        func text(_ status: Int, _ code: String) -> String? { Refusal(status: status, answer: json(#"{"error":{"code":"\#(code)"}}"#))?.undoText }
        XCTAssertFalse(text(409, "conflict")?.contains("bandyk") == true)
        XCTAssertTrue(text(503, "conflict")?.contains("Bandyk") == true)
        XCTAssertEqual(text(400, "invalid_transition"), "Tai jau atšaukta")
    }

    func testAFolderNameStaysAfterAMoveOnAnOlderServer() throws {
        let text = #"{"id":5,"status":"todo","queue":"claude","folder":"X:\\garden"}"#
        let card = try XCTUnwrap(BoardCard(json(text), byFolder: true))
        var moves = BoardMoves()
        moves.start(5, to: .doing)
        moves.confirm(5, version: 1, card: BoardCard(json(text)))
        XCTAssertEqual(moves.latest(card).projectName, "garden")
    }

    func testLinkAndUndo() {
        let link = TaskCalls.link(tasks: [12, 140], project: 7)
        XCTAssertEqual([link.method, link.path], ["POST", "/api/tasks/link"])
        XCTAssertEqual(link.body, json(#"{ "ids": [12, 140], "project": 7 }"#))
        XCTAssertEqual(TaskCalls.link(tasks: [12], project: nil).body, json(#"{ "ids": [12], "project": null }"#))
        let undo = TaskCalls.undo("1a2b3c4d")
        XCTAssertEqual([undo.method, undo.path], ["POST", "/api/tasks/undo"])
        XCTAssertEqual(undo.body, json(#"{ "undo_id": "1a2b3c4d" }"#))
    }

    func testRefusalsHaveTheirOwnWords() {
        func text(_ status: Int, _ error: String) -> String? { Refusal(status: status, answer: json(#"{"ok":false,"error":\#(error)}"#))?.text }
        let texts = [
            text(409, #"{"code":"conflict","field":"aliases"}"#), text(503, #"{"code":"conflict"}"#), text(409, #"{"code":"conflict"}"#),
            text(400, #"{"code":"invalid_transition","field":"project"}"#), text(400, #"{"code":"invalid_transition"}"#), text(409, #"{"code":"ambiguous"}"#),
            text(400, #"{"code":"validation","field":"waiting_on"}"#), text(404, #"{"code":"not_found"}"#),
            text(409, #"{"code":"limit_projects","details":{"limit":5,"items":[]}}"#), text(409, #"{"code":"limit_area_projects","details":{"limit":2,"items":[]}}"#),
        ]
        XCTAssertFalse(texts.contains(nil))
        XCTAssertEqual(Set(texts).count, texts.count)
    }
}
