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

    /// The overview of the three servers: with the words, with the board and without the words, without both.
    func testWhatTheServerSays() {
        let told = ServerFeatures(overview: json(#"{"ok":true,"features":["board","move","move_focus","link","task_expect","project_kinds","project_client_id","project_pause_id","something_new"],"today":"…"}"#))
        XCTAssertTrue(told.projects && told.claude && told.claudeStages && told.moveFocus && told.projectKey && told.projectPause)

        var between = ServerFeatures()
        between.learn(board: true)
        between.learn(overview: json(#"{"ok":true,"counts":{"open":1},"claude_queue":{"open":2,"analysis":0}}"#))
        XCTAssertEqual(between, .current)
        XCTAssertTrue(between.projects)
        XCTAssertFalse(between.moveFocus || between.projectKey || between.projectPause)

        // The board says nothing of the words, and a word is not kept after the server went back to an older version.
        var back = told
        back.learn(board: true)
        XCTAssertEqual(back, told)
        back.learn(overview: json(#"{"ok":true,"counts":{"open":1},"claude_queue":{"open":2}}"#))
        XCTAssertFalse(back.moveFocus || back.projectKey || back.projectPause)
    }

    private var telling: ServerFeatures { ServerFeatures(overview: json(#"{"features":["board","project_kinds","move_focus","project_client_id","project_pause_id"]}"#)) }

    func testANewProjectWithAKey() throws {
        var form = ProjectForm(kinds: true)
        form.title = "Sodas"
        form.status = .active
        guard case .send(let first) = ProjectStep.next(form, sent: nil, key: "k-1", telling) else { return XCTFail("nothing was sent before") }
        XCTAssertEqual(first["client_id"].string, "k-1")
        XCTAssertNil(first.object["pause_id"])

        // The answer was lost and the form was changed, also over a restart: the same request to the letter, the rest as a change.
        let draft = ProjectDraft(id: nil, before: ProjectForm(kinds: true), form: form, sent: ProjectSent.trying(first, form, known: [], after: nil), key: "k-1")
        let read = try JSONDecoder().decode(ProjectDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(read, draft)
        var later = read.form
        later.why = "Uogoms"
        XCTAssertEqual(ProjectStep.next(later, sent: read.sent, key: "k-1", pausing: 5, telling), .again(first))
        XCTAssertEqual(try XCTUnwrap(read.sent).changes(to: later, over: form), .object(["why": .string("Uogoms")]))

        // Over the limit nothing was written: the same key, and the goal that gives way.
        guard case .send(let paused) = ProjectStep.next(form, sent: nil, key: "k-1", pausing: 5, telling) else { return XCTFail("a refusal is an answer") }
        XCTAssertEqual(paused, first.merging(.object(["pause_id": .number(5)])))
    }

    func testANewProjectOnAServerWithoutKeys() {
        var form = ProjectForm(kinds: true)
        form.title = "Sodas"
        for features in [ServerFeatures(), .current] {
            guard case .send(let fields) = ProjectStep.next(form, sent: nil, key: "k-1", pausing: 5, features) else { return XCTFail("nothing was sent before") }
            XCTAssertEqual(fields, form.created())
            let sent = ProjectSent.trying(fields, form, known: [7], after: nil)
            XCTAssertFalse(sent.hasKey)
            XCTAssertEqual(ProjectStep.next(form, sent: sent, key: "k-1", features), .look)
            // The server learned the keys meanwhile: that try had none.
            XCTAssertEqual(ProjectStep.next(form, sent: sent, key: "k-1", telling), .look)
            // It went back to the older version: the key would be refused.
            let keyed = ProjectSent.trying(fields.merging(.object(["client_id": .string("k-1")])), form, known: [7], after: nil)
            XCTAssertEqual(ProjectStep.next(form, sent: keyed, key: "k-1", features), .look)
        }
    }

    /// The answer to a change was lost too, and the person typed the first title again: the project as it is decides.
    func testALostChangeOfANewProject() {
        var first = ProjectForm(kinds: true)
        first.title = "Sodas"
        var second = first
        second.title = "Daržas"
        var sent = ProjectSent.trying(.object([:]), first, known: [], after: nil)
        sent.made = 7
        sent.forms.append(second)
        for features in [telling, .current] { XCTAssertEqual(ProjectStep.next(second, sent: sent, key: "k-1", features), .change(7)) }

        var there = second
        there.notes = "Parašyta kitur"
        XCTAssertEqual(sent.changes(to: first, over: there), .object(["title": .string("Sodas")]))
        XCTAssertEqual(sent.changes(to: second, over: there), .object([:]))
        // It had not got through.
        XCTAssertEqual(sent.changes(to: second, over: first), .object(["title": .string("Daržas")]))
    }

    /// A refusal after a lost answer says nothing of the lost one, unless the server has looked for the key.
    func testARefusalAfterALostAnswer() throws {
        var form = ProjectForm(kinds: true)
        form.title = "Sodas"
        let fields = ProjectStep.fields(form, key: "k-1", telling)
        let lost = ProjectSent.trying(fields, form, known: [7], after: nil)
        let refused = try XCTUnwrap(Refusal(status: 400, answer: json(#"{"error":{"code":"validation","field":"area"}}"#)))
        XCTAssertNil(ProjectSent.left(refused, before: nil))
        let left = try XCTUnwrap(ProjectSent.left(refused, before: lost))
        var other = form
        other.title = "Daržas"
        // The corrected form under the same key, and on a server without keys the list first.
        XCTAssertEqual(ProjectStep.next(other, sent: left, key: "k-1", telling), .send(ProjectStep.fields(other, key: "k-1", telling)))
        XCTAssertEqual(ProjectStep.next(other, sent: left, key: "k-1", .current), .look)
        // Both titles are looked for.
        let both = ProjectSent.trying(ProjectStep.fields(other, key: "k-1", telling), other, known: [], after: left)
        XCTAssertFalse(both.refused)
        for title in ["Sodas", "Daržas"] {
            XCTAssertEqual(both.twin(in: ProjectInfo.list(json(#"{"items":[{"id":7,"title":"\#(title)"},{"id":9,"title":"\#(title)"}]}"#)))?.id, 9)
        }
        let full = try XCTUnwrap(Refusal(status: 409, answer: json(#"{"error":{"code":"limit_projects","details":{"limit":5,"items":[]}}}"#)))
        XCTAssertNil(ProjectSent.left(full, before: lost))
    }

    func testPauseIsOnlyForAnActiveGoal() {
        var form = ProjectForm(kinds: true)
        form.title = "Sodas"
        XCTAssertNil(ProjectStep.fields(form, key: "k", pausing: 5, telling).object["pause_id"])
        form.status = .active
        let paused = ProjectStep.fields(form, key: "k", pausing: 5, telling)
        XCTAssertEqual(paused["pause_id"].int, 5)
        form.kind = .program
        XCTAssertNil(ProjectStep.fields(form, key: "k", pausing: 5, telling).object["pause_id"])
        // A server that takes the key and not the pause does not get the old request.
        form.kind = .goal
        let half = ServerFeatures(overview: json(#"{"features":["board","project_kinds","project_client_id"]}"#))
        XCTAssertEqual(ProjectStep.next(form, sent: ProjectSent.trying(paused, form, known: [], after: nil), key: "k", half), .look)
    }

    func testAKeyUsedBefore() throws {
        let changed = try XCTUnwrap(Refusal(status: 409, answer: json(#"{"ok":false,"error":{"code":"conflict","field":"client_id","message":"…","details":{"reason":"changed","project":{"id":7,"title":"Sodas"}}}}"#)))
        guard case .changed(let project) = changed.used else { return XCTFail("changed") }
        XCTAssertEqual(project?.id, 7)
        let undone = try XCTUnwrap(Refusal(status: 409, answer: json(#"{"ok":false,"error":{"code":"conflict","field":"client_id","message":"…","details":{"reason":"undone"}}}"#)))
        XCTAssertEqual(undone.used, .undone)
        XCTAssertNotEqual(changed.text, undone.text)
        XCTAssertNil(Refusal(status: 409, answer: json(#"{"ok":false,"error":{"code":"conflict","field":"aliases","message":"…"}}"#))?.used)
    }

    /// Back from the closed ones when the main ones of today are full: the same move, out of them.
    func testAMoveOutOfTheMainOnes() throws {
        let card = try XCTUnwrap(BoardCard(json(#"{"id":3,"status":"done","updated_at":"2026-12-25T08:00:00.000Z","in_focus":true}"#)))
        let fields = json(#"{"status":"doing","pause_id":9}"#)
        XCTAssertNil(TaskCalls.move(card, fields).body?.object["focus"])
        let again = TaskCalls.move(card, fields, leavesFocus: true)
        XCTAssertEqual(again.path, "/api/tasks/3/move")
        XCTAssertEqual(again.body, json(#"{"to":"doing","pause_id":9,"focus":false,"from":"done","updated_at":"2026-12-25T08:00:00.000Z"}"#))
        let full = try XCTUnwrap(Refusal(status: 409, answer: json(#"{"ok":false,"error":{"code":"limit_focus","field":"focus","message":"…","details":{"limit":3,"date":"2026-12-25","items":[{"id":4,"title":"Tvora","estimate_min":30,"line":"…"}]}}}"#)))
        XCTAssertEqual(full.choices.map(\.id), [4])
        XCTAssertTrue(full.text.contains("3"))
    }

    func testANewProjectWithoutAnAnswer() throws {
        let sent = ProjectSent(titles: ["Sodas"], known: [7])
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
