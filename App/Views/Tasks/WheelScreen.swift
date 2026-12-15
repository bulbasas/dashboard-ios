import DashKit
import Observation
import SwiftUI

/// How the owner rates each area of life, 1...10, day by day. Kept on this iPhone.
@MainActor
@Observable
final class WheelRatings {
    struct Mark: Codable, Equatable {
        var day: String
        var score: Int
    }

    private static let key = "wheel.v1"
    private(set) var marks: [String: [Mark]] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let saved = try? JSONDecoder().decode([String: [Mark]].self, from: data) {
            marks = saved
        }
    }

    func score(_ code: String) -> Int? { marks[code]?.last?.score }

    /// The rating a week ago or before, to show where it moved.
    func earlier(_ code: String) -> Int? {
        guard let limit = Day.shifted(Day.today(), by: -7) else { return nil }
        return marks[code]?.last { $0.day <= limit }?.score
    }

    func set(_ code: String, _ score: Int) {
        let today = Day.today()
        var list = marks[code] ?? []
        if list.last?.day == today { list.removeLast() }
        list.append(Mark(day: today, score: min(max(score, 1), 10)))
        marks[code] = Array(list.suffix(400))
        if let data = try? JSONEncoder().encode(marks) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    var rated: Bool { marks.values.contains { !$0.isEmpty } }
}

struct WheelArea: Identifiable, Equatable {
    let code: String
    let name: String
    let emoji: String
    let standard: String?
    let open: Int
    let overdue: Int
    let projects: Int
    let color: Color

    var id: String { code }

    private static let palette: [Color] = [.blue, .teal, .pink, .orange, .green, .yellow, .purple, .indigo, .mint, .red]

    static func list(_ json: JSON) -> [WheelArea] {
        let items = json["items"].array.filter { !$0["archived"].bool }
        return items.enumerated().compactMap { index, area in
            guard let code = area["code"].string else { return nil }
            return WheelArea(code: code, name: area["name"].string ?? code, emoji: area["emoji"].string ?? "•", standard: area["standard"].string,
                             open: area["open_tasks"].int ?? 0, overdue: area["overdue_tasks"].int ?? 0, projects: area["active_projects"].int ?? 0,
                             color: palette[index % palette.count])
        }
    }
}

/// The wheel of life: every area is a slice, filled as far as the owner rates it. A lopsided wheel shows where the next step belongs.
struct WheelScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    let add: (String) -> Void

    @State private var ratings = WheelRatings()
    @State private var areas = Resource()
    @State private var done = Resource()
    @State private var tasks = Resource()
    @State private var selected: String?
    @State private var rating = false

    private var list: [WheelArea] { WheelArea.list(areas.json) }

    var body: some View {
        let list = list
        let chosen = list.first { $0.code == selected }
        ScrollView {
            VStack(spacing: 14) {
                Freshness(resource: areas)
                if !list.isEmpty {
                    Wheel(areas: list, ratings: ratings, selected: $selected, rating: rating)
                        .frame(maxWidth: 380)
                        .aspectRatio(1, contentMode: .fit)
                        .padding(.horizontal, 8)
                    Toggle(isOn: $rating.animation()) {
                        Label(rating ? "Brauk pirštu per ratą" : "Vertinti", systemImage: "hand.draw")
                    }
                    .toggleStyle(.button)
                    .buttonBorderShape(.capsule)
                    if let chosen {
                        areaCard(chosen)
                    } else {
                        hint(list)
                    }
                    overview(list)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .page()
        .refreshable { await load() }
        .task(id: center.version) { await load() }
        .task(id: selected) {
            await loadTasks()
        }
        .onChange(of: center.version) {
            Task { await loadTasks() }
        }
    }

    private func loadTasks() async {
        guard let selected else { return }
        await center.refresh([tasks]) {
            await tasks.load("/api/tasks", ["view": "all", "area": selected, "limit": "6"], model: model)
        }
    }

    /// Tasks closed in the last two weeks, for the area.
    private func closed(_ code: String) -> Int {
        done.json["items"].array.filter { $0["area"].string == code }.count
    }

    private func load() async {
        async let a: Void = areas.load("/api/tasks/areas", model: model)
        async let b: Void = done.load("/api/tasks", ["view": "done", "limit": "200"], model: model)
        _ = await (a, b)
    }

    @ViewBuilder private func hint(_ list: [WheelArea]) -> some View {
        Card(title: "Kur kitas žingsnis?", symbol: "lightbulb.fill", tint: Theme.amber) {
            if let weak = list.filter({ ratings.score($0.code) != nil }).min(by: { (ratings.score($0.code) ?? 0) < (ratings.score($1.code) ?? 0) }) {
                Text("Mažiausiai dabar – \(weak.emoji) \(weak.name): \(ratings.score(weak.code) ?? 0) iš 10.")
                Text(weak.open == 0 ? "Šioje srityje nėra nė vienos užduoties. Vienas mažas žingsnis jau pakeltų ratą." : "Atvirų užduočių: \(weak.open). Pasirink vieną šiandienai.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Atidaryti \(weak.name)") { withAnimation { selected = weak.code } }
                    .buttonStyle(.bordered)
            } else {
                Text("Įvertink kiekvieną gyvenimo sritį nuo 1 iki 10: paspausk „Vertinti“ ir brauk pirštu nuo rato vidurio. Kuo lygesnis ratas, tuo ramiau rieda.")
                    .font(.subheadline)
            }
        }
    }

    @ViewBuilder private func areaCard(_ area: WheelArea) -> some View {
        let score = ratings.score(area.code)
        Card {
            HStack {
                Text(area.emoji).font(.largeTitle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(area.name).font(.title3.weight(.semibold))
                    if let before = ratings.earlier(area.code), let score, before != score {
                        Text(score > before ? "▲ nuo \(before)" : "▼ nuo \(before)")
                            .font(.footnote)
                            .foregroundStyle(score > before ? Color.green : Color.red)
                    }
                }
                Spacer()
                Stepper(value: Binding(get: { score ?? 5 }, set: { ratings.set(area.code, $0) }), in: 1...10) {
                    Text(score.map { "\($0)" } ?? "–")
                        .font(.title.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(area.color)
                        .contentTransition(.numericText())
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(width: 150)
            }
            if let standard = area.standard {
                Text(standard).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                count("\(area.open)", "atviros", .primary)
                count("\(area.overdue)", "vėluoja", area.overdue > 0 ? .red : .primary)
                count("\(area.projects)", "projektai", .primary)
                count("\(closed(area.code))", "atlikta per 14 d.", .green)
            }
            let items = tasks.json["items"].array.compactMap(TaskItem.init).filter { !center.hides($0.id) && $0.area == area.code }
            ForEach(items.prefix(5)) { item in
                Divider()
                TaskRow(item: item, showArea: false)
            }
            Divider()
            Button {
                add(area.code)
            } label: {
                Label("Žingsnis šiai sričiai", systemImage: "plus.circle.fill")
            }
        }
        .transition(.opacity)
    }

    private func count(_ value: String, _ name: String, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).monospacedDigit().foregroundStyle(tint)
            Text(name).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func overview(_ list: [WheelArea]) -> some View {
        Card(title: "Visos sritys", symbol: "chart.bar.fill", tint: Theme.accent) {
            ForEach(list) { area in
                Button {
                    withAnimation { selected = selected == area.code ? nil : area.code }
                } label: {
                    HStack(spacing: 10) {
                        Text(area.emoji)
                        Text(area.name).lineLimit(1).frame(width: 96, alignment: .leading)
                        GeometryReader { box in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.quaternary)
                                Capsule().fill(area.color).frame(width: box.size.width * CGFloat(ratings.score(area.code) ?? 0) / 10)
                            }
                        }
                        .frame(height: 8)
                        Text(ratings.score(area.code).map { "\($0)" } ?? "–").monospacedDigit().frame(width: 24, alignment: .trailing)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The drawing itself. A tap picks a slice; in rating mode a finger dragged from the middle sets how full it is.
private struct Wheel: View {
    let areas: [WheelArea]
    let ratings: WheelRatings
    @Binding var selected: String?
    let rating: Bool
    @State private var tick = 0

    var body: some View {
        GeometryReader { box in
            let side = min(box.size.width, box.size.height)
            let middle = CGPoint(x: box.size.width / 2, y: box.size.height / 2)
            let radius = side / 2 - 30
            let step = 360.0 / Double(max(areas.count, 1))
            ZStack {
                Canvas { context, _ in
                    for (index, area) in areas.enumerated() {
                        let from = Angle.degrees(-90 + step * Double(index) + 1.2)
                        let to = Angle.degrees(-90 + step * Double(index + 1) - 1.2)
                        let chosen = selected == area.code
                        context.fill(slice(middle, radius, from, to), with: .color(area.color.opacity(chosen ? 0.22 : 0.10)))
                        if let score = ratings.score(area.code) {
                            context.fill(slice(middle, radius * CGFloat(score) / 10, from, to), with: .color(area.color.opacity(selected == nil || chosen ? 0.92 : 0.5)))
                        }
                        if let before = ratings.earlier(area.code), before != ratings.score(area.code) {
                            var arc = Path()
                            arc.addArc(center: middle, radius: radius * CGFloat(before) / 10, startAngle: from, endAngle: to, clockwise: false)
                            context.stroke(arc, with: .color(.primary.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                    }
                    for ring in 1...10 {
                        let r = radius * CGFloat(ring) / 10
                        context.stroke(Path(ellipseIn: CGRect(x: middle.x - r, y: middle.y - r, width: r * 2, height: r * 2)),
                                       with: .color(.primary.opacity(ring == 10 ? 0.25 : 0.07)), lineWidth: ring == 10 ? 1 : 0.5)
                    }
                }
                ForEach(Array(areas.enumerated()), id: \.element.id) { index, area in
                    let angle = (-90 + step * (Double(index) + 0.5)) * .pi / 180
                    Text(area.emoji)
                        .font(.system(size: selected == area.code ? 26 : 20))
                        .position(x: middle.x + cos(angle) * (radius + 16), y: middle.y + sin(angle) * (radius + 16))
                        .animation(.snappy, value: selected)
                }
                VStack(spacing: 0) {
                    Text(average).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    Text("balansas").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(width: 74, height: 74)
                .background(.background, in: Circle())
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                .allowsHitTesting(false)
            }
            .contentShape(Circle())
            .onTapGesture { point in
                guard !rating, let index = slot(point, middle, radius, step) else { return }
                withAnimation(.snappy) { selected = selected == areas[index].code ? nil : areas[index].code }
            }
            .gesture(rating ? DragGesture(minimumDistance: 0).onChanged { value in
                guard let index = slot(value.location, middle, radius, step) else { return }
                let far = hypot(value.location.x - middle.x, value.location.y - middle.y)
                let score = min(max(Int((far / radius * 10).rounded(.up)), 1), 10)
                let code = areas[index].code
                if ratings.score(code) != score || selected != code {
                    ratings.set(code, score)
                    selected = code
                    tick += 1
                }
            } : nil)
            .sensoryFeedback(.selection, trigger: tick)
            .accessibilityElement()
            .accessibilityLabel("Gyvenimo ratas, balansas \(average)")
        }
    }

    private var average: String {
        let scores = areas.compactMap { ratings.score($0.code) }
        return scores.isEmpty ? "–" : Fmt.number(Double(scores.reduce(0, +)) / Double(scores.count), digits: 1)
    }

    private func slice(_ middle: CGPoint, _ radius: CGFloat, _ from: Angle, _ to: Angle) -> Path {
        var path = Path()
        path.move(to: middle)
        path.addArc(center: middle, radius: radius, startAngle: from, endAngle: to, clockwise: false)
        path.closeSubpath()
        return path
    }

    /// Which slice is under the finger.
    private func slot(_ point: CGPoint, _ middle: CGPoint, _ radius: CGFloat, _ step: Double) -> Int? {
        let dx = point.x - middle.x, dy = point.y - middle.y
        guard !areas.isEmpty, hypot(dx, dy) <= radius + 34 else { return nil }
        var degrees = atan2(dy, dx) * 180 / .pi + 90
        if degrees < 0 { degrees += 360 }
        return min(Int(degrees / step), areas.count - 1)
    }
}
