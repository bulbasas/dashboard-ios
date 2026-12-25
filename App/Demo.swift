#if DEBUG
import DashKit
import Foundation
import SwiftUI

/// The app without a server, for pictures of its screens: `-demo YES` at the launch. Everything here is made up.
enum Demo {
    static let isOn = UserDefaults.standard.bool(forKey: "demo")
    /// `-demo.screen board`: the app opens right there; without it the app opens as always.
    static let screen = isOn ? UserDefaults.standard.string(forKey: "demo.screen") : nil
    static let address = URL(string: "https://made-up-server.invalid")!

    /// Every launch begins the same.
    static func begin() {
        DiskCache.answers.clear()
        DiskCache.drafts.clear()
        BoardChoice.forget()
        if screen == "claude" || screen == "waiting" { UserDefaults.standard.set(BoardQueue.claude.rawValue, forKey: BoardChoice.queue) }
    }
}

/// One screen in its usual place, for a picture without a finger.
struct DemoStage: View {
    let screen: String
    @State private var center = TaskCenter()
    @State private var tab = AppTab.tasks

    var body: some View {
        TabView(selection: $tab) {
            Tab("Šiandien", systemImage: "sun.max.fill", value: AppTab.today) { Color.clear }
            Tab("Užduotys", systemImage: "checklist", value: AppTab.tasks) { stage }
            Tab("Dienoraštis", systemImage: "book.closed.fill", value: AppTab.diary) { Color.clear }
            Tab("Sveikata", systemImage: "heart.fill", value: AppTab.health) { Color.clear }
        }
    }

    @ViewBuilder private var stage: some View {
        switch screen {
        case "projects": NavigationStack { ProjectsScreen() }.taskDesk(center)
        case "project": NavigationStack { ProjectPage(id: 1, title: "Sodo namelis") }.taskDesk(center)
        case "form": DemoForm(center: center)
        default: TasksScreen(board: true)
        }
    }
}

private struct DemoForm: View {
    @Environment(AppModel.self) private var model
    let center: TaskCenter
    @State private var project: ProjectInfo?

    var body: some View {
        NavigationStack { ProjectPage(id: 1, title: "Sodo namelis") }
            .taskDesk(center)
            .task {
                guard let answer = try? await model.api?.run(TaskCalls.project(1)) else { return }
                project = ProjectInfo(answer["project"])
            }
            .sheet(item: $project) { ProjectEditor(project: $0, kinds: true).environment(center) }
    }
}

/// Answers every request of the app; nothing goes to the network.
final class DemoServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        var query: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] { query[item.name] = item.value }
        let answer = DemoData.shared.answer(request.httpMethod ?? "GET", url.path(), query, body())
        let response = HTTPURLResponse(url: url, statusCode: answer == nil ? 404 : 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: answer ?? [:])) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    /// The body comes here as a stream.
    private func body() -> [String: Any] {
        guard let stream = request.httpBodyStream else { return [:] }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

private final class DemoData: @unchecked Sendable {
    typealias Fields = [String: Any]
    static let shared = DemoData()

    private let lock = NSLock()
    private var tasks: [Fields]
    private let projects: [Fields]
    private let areas: [Fields] = [
        ["code": "home", "name": "Namai", "emoji": "🏡", "open_tasks": 5],
        ["code": "trips", "name": "Kelionės", "emoji": "🧭", "open_tasks": 3],
        ["code": "code", "name": "Programavimas", "emoji": "💻", "open_tasks": 7],
    ]

    private init() {
        let today = Day.today()
        func day(_ shift: Int) -> String { Day.shifted(today, by: shift) ?? today }
        func mine(_ id: Int, _ title: String, _ status: String, _ more: Fields = [:]) -> Fields {
            (["id": id, "title": title, "status": status, "priority": 3, "updated_at": "2026-01-01T08:00:00.000Z"] as Fields).merging(more) { $1 }
        }
        func claude(_ id: Int, _ title: String, _ status: String, _ more: Fields = [:]) -> Fields {
            mine(id, title, status, (["queue": "claude", "board_id": "T-\(id)", "area": "code"] as Fields).merging(more) { $1 })
        }
        let shed: Fields = ["project_id": 1, "project": "Sodo namelis", "area": "home"]
        let hills: Fields = ["project_id": 2, "project": "Žygis per kalnus vasarą", "area": "trips"]
        let weather: Fields = ["project_id": 3, "project": "Orų stotelė", "area": "code"]
        func with(_ base: Fields, _ more: Fields) -> Fields { base.merging(more) { $1 } }
        tasks = [
            mine(101, "Išrinkti dažus tvorai", "inbox"),
            mine(102, "Sutvarkyti dviračio stabdžius", "inbox", ["area": "home"]),
            mine(103, "Išmokti rišti jūrinius mazgus", "someday"),
            mine(104, "Nupirkti lentų terasai ir sutarti dėl pristatymo iki vartų", "todo", with(shed, ["priority": 1, "due": day(1), "due_flag": "soon", "in_focus": true])),
            mine(105, "Užsakyti nakvynę kalnų trobelėje", "todo", with(hills, ["priority": 2, "due": day(-2), "due_flag": "overdue"])),
            mine(106, "Pasodinti serbentus", "todo", with(shed, ["due": day(9)])),
            mine(107, "Perskaityti žygio aprašymą", "todo", hills),
            mine(108, "Nudažyti langines", "doing", with(shed, ["priority": 2])),
            mine(109, "Pakeisti stogo lataką", "waiting", with(shed, ["waiting_on": "Meistro atsakymo dėl kainos", "due": day(5)])),
            mine(110, "Išvalyti kaminą", "done", with(shed, ["closed_at": "2026-01-03T10:00:00.000Z"])),
            mine(111, "Skolintis palapinę", "cancelled", with(hills, ["closed_at": "2026-01-02T10:00:00.000Z"])),
            claude(41, "Vėjo greičio grafikas", "inbox", weather),
            claude(42, "Pranešimas, kai prasideda lietus", "someday", weather),
            claude(43, "Sutvarkyti temperatūros šuolius, kai jutiklis trumpam atsijungia", "todo", with(weather, ["priority": 1, "due": day(3)])),
            claude(44, "Perrašyti nustatymų puslapį", "todo", ["priority": 4]),
            claude(45, "Istorijos eksportas į lentelę", "doing", with(weather, ["priority": 2, "session_id": "0a1b2c3d4e5f", "remote_control_url": "https://example.org/session"])),
            claude(46, "Kodėl naktį dingsta duomenys", "analysis", weather),
            claude(47, "Naujos piktogramos", "waiting", with(weather, ["waiting_on": "Pasirinkti vieną iš trijų spalvų variantų", "waits_owner": true, "session_id": "9f8e7d6c5b4a", "remote_control_url": "https://example.org/session"])),
            claude(48, "Slėgio rodiklis pirmame puslapyje", "done", with(weather, ["closed_at": "2026-01-03T10:00:00.000Z", "result": "Rodiklis pridėtas"])),
        ]
        projects = [
            ["id": 1, "title": "Sodo namelis", "kind": "goal", "status": "active", "area": "home", "priority": 1, "due": day(60),
             "outcome": "Namelyje galima nakvoti: stogas sandarus, yra terasa ir šviesa.", "why": "Savaitgaliai be skubėjimo namo."],
            ["id": 2, "title": "Žygis per kalnus vasarą", "kind": "goal", "status": "plan", "area": "trips", "priority": 2],
            ["id": 3, "title": "Orų stotelė", "kind": "program", "status": "active", "area": "code", "priority": 3, "aliases": ["orai", "X:\\orai"]],
            ["id": 4, "title": "Senų nuotraukų albumas", "kind": "goal", "status": "paused", "area": "home", "priority": 3],
            ["id": 5, "title": "Knygų lentyna", "kind": "goal", "status": "done", "area": "home", "priority": 3],
        ]
    }

    func answer(_ method: String, _ path: String, _ query: [String: String], _ body: Fields) -> Fields? {
        lock.lock()
        defer { lock.unlock() }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "api", parts[1] == "tasks" else { return nil }
        let rest = Array(parts.dropFirst(2))
        switch (method, rest.first ?? "", rest.count) {
        case ("GET", _, 0):
            let open = shown(tasks.filter { !closed($0) && (query["queue"] == "all" || ($0["queue"] == nil) == (query["queue"] != "claude")) })
            return ["ok": true, "items": open, "total": open.count]
        case ("GET", "areas", 1): return ["ok": true, "items": areas]
        case ("GET", "overview", 1): return ["ok": true, "features": ["board", "move", "link", "project_kinds"], "counts": ["today": 3, "inbox": 2, "all": 9], "claude_queue": ["open": 7, "analysis": 1, "backlog": 1]]
        case ("GET", "projects", 1): return ["ok": true, "items": projects.map(counted)]
        case ("GET", "projects", 2):
            guard let project = projects.first(where: { "\($0["id"] ?? "")" == rest[1] }) else { return nil }
            return ["ok": true, "project": counted(project), "steps": shown(tasks.filter { "\($0["project_id"] ?? "")" == rest[1] })]
        case ("GET", "board", 1): return board(query)
        case ("GET", _, 1): return tasks.first { "\($0["id"] ?? "")" == rest[0] }.map { ["ok": true, "task": named($0)] as Fields }
        case ("POST", _, 2) where rest[1] == "move":
            guard let at = tasks.firstIndex(where: { "\($0["id"] ?? "")" == rest[0] }) else { return nil }
            tasks[at]["status"] = body["to"]
            for key in ["waiting_on", "result"] { if let value = body[key] { tasks[at][key] = value } }
            return ["ok": true, "item": named(tasks[at]), "undo_id": "1a2b3c4d"]
        default: return nil
        }
    }

    private func closed(_ task: Fields) -> Bool { ["done", "cancelled"].contains(task["status"] as? String ?? "") }
    private func shown(_ list: [Fields]) -> [Fields] { list.map(named) }

    /// With the name of the area.
    private func named(_ item: Fields) -> Fields {
        guard let area = areas.first(where: { $0["code"] as? String == item["area"] as? String }) else { return item }
        return item.merging(["area_name": area["name"] ?? "", "area_emoji": area["emoji"] ?? ""]) { $1 }
    }

    private func counted(_ project: Fields) -> Fields {
        let own = tasks.filter { $0["project_id"] as? Int == project["id"] as? Int && $0["status"] as? String != "cancelled" }
        var out = named(project)
        out["done_count"] = own.filter(closed).count
        out["total_count"] = own.count
        out["waits_owner_count"] = own.filter { $0["waits_owner"] as? Bool == true }.count
        if let next = own.first(where: { $0["status"] as? String == "todo" }) { out["next_step"] = ["id": next["id"] ?? 0, "title": next["title"] ?? ""] as Fields }
        return out
    }

    private func board(_ query: [String: String]) -> Fields {
        let scope = query["scope"] ?? "me"
        let list = tasks.filter { task in
            if scope != "all" && (task["queue"] == nil) != (scope == "me") { return false }
            guard let project = query["project"] else { return true }
            return project == "0" ? task["project_id"] == nil : "\(task["project_id"] ?? "")" == project
        }
        let keys = ["inbox", "someday", "todo", "doing", "analysis", "waiting", "done"].filter { scope != "me" || $0 != "analysis" }
        return ["ok": true, "scope": scope, "columns": keys.map { key -> Fields in
            let own = list.filter { key == "done" ? closed($0) : $0["status"] as? String == key }
            return ["key": key, "count": own.count, "items": shown(own)]
        }]
    }
}
#endif
