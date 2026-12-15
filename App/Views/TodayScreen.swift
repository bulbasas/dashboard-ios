import Charts
import DashKit
import SwiftUI

/// The first page, laid out like a sports-recovery dashboard: dark tiles with one large number each.
struct TodayScreen: View {
    @Environment(AppModel.self) private var model
    @State private var home = Resource()
    @State private var sleep = Resource()
    @State private var power = Resource()
    @State private var desk = Resource()
    @State private var agenda = Resource()
    @State private var center = TaskCenter()
    @State private var settings = false
    @Environment(\.scenePhase) private var scene

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                GlassEffectContainer(spacing: 12) {
                  VStack(spacing: 12) {
                    Freshness(resource: home)
                    if !home.json.isNull {
                        alerts
                        LazyVGrid(columns: columns, spacing: 12) { top }
                        battery
                        health
                        stress
                        LazyVGrid(columns: columns, spacing: 12) { small }
                        tasks
                    }
                  }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .page()
            .navigationTitle("Šiandien")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Nustatymai", systemImage: "gearshape") { settings = true }
                }
            }
            .refreshable { await load(force: true) }
            .task {
                HealthSync.shared.watch(api: model.api)
                await load()
            }
            .onChange(of: scene) { _, now in
                if now == .active { Task { await load() } }
            }
            .onChange(of: center.version) {
                Task { await loadTasks() }
            }
            .sheet(isPresented: $settings) { SettingsScreen() }
        }
        .taskDesk(center)
    }

    /// First what the server has, at once; then the fresh readings of Apple Health go up and the page loads again.
    private func load(force: Bool = false) async {
        await show()
        let before = HealthSync.shared.phase
        await HealthSync.shared.sync(api: model.api, force: force)
        if case .done(_, let rows) = HealthSync.shared.phase, HealthSync.shared.phase != before, rows > 0 { await show() }
    }

    private func show() async {
        async let a: Void = home.load("/api/home", model: model)
        async let b: Void = sleep.load("/api/d/sleep", model: model)
        async let c: Void = power.load("/api/d/battery", model: model)
        async let d: Void = loadTasks()
        _ = await (a, b, c, d)
    }

    /// The numbers from the overview, the tasks themselves from the list of today.
    private func loadTasks() async {
        await center.refresh([agenda]) {
            async let a: Void = desk.load("/api/tasks/overview", model: model)
            async let b: Void = agenda.load("/api/tasks", ["view": "today", "limit": "20"], model: model)
            _ = await (a, b)
        }
    }

    @ViewBuilder private var alerts: some View {
        ForEach(Array(home.json["alerts"].array.filter { !$0["ok"].bool }.enumerated()), id: \.offset) { _, alert in
            NavigationLink { reason(alert) } label: {
                DarkTile(title: alert["title_lt"].string ?? "Dėmesio", link: true) {
                    if let detail = alert["detail_lt"].string {
                        Text(detail).font(.subheadline).foregroundStyle(.orange).multilineTextAlignment(.leading)
                    }
                }
            }
        }
    }

    /// The page with the marker a warning is about.
    @ViewBuilder private func reason(_ alert: JSON) -> some View {
        switch alert["rule"].string {
        case "rhr_high": HealthMetricsDetail(only: "rhr")
        case "hrv_low": HealthMetricsDetail(only: "hrv")
        case "wrist_temp_high": HealthMetricsDetail(only: "temp")
        case "resp_rate_high": HealthMetricsDetail(only: "resp")
        case "spo2_low": HealthMetricsDetail(only: "spo2")
        case "sleep_short": SleepDetail(json: sleep.json)
        case "recovery_low_streak": RecoveryDetail(recovery: home.json["recovery"])
        case "weight_drift": WeightDetail(weight: home.json["weight"])
        default: AlertDetail(alert: alert, home: home.json)
        }
    }

    // MARK: The four large tiles

    @ViewBuilder private var top: some View {
        let json = home.json
        let day = json["recovery"]["today"]
        let score = day["score"].int
        NavigationLink { RecoveryDetail(recovery: json["recovery"]) } label: {
            DarkTile(title: "Atsigavimas", link: true) {
                BigNumber(score.map(String.init) ?? "–", unit: "%", tint: Dark.band(score))
                Text(score.map { RecoveryBand(score: $0).name } ?? "Nėra duomenų").foregroundStyle(.secondary)
                Meter(share: Double(score ?? 0) / 100, tint: Dark.band(score))
            }
        }
        let night = sleep.json
        let hours = night["last"]["total"].double ?? json["sleep"]["last"]["total"].double
        NavigationLink { SleepDetail(json: night) } label: {
            DarkTile(title: "Miegas", link: true) {
                BigNumber(night["score"].int.map(String.init) ?? hours.map { Fmt.number($0, digits: 1) } ?? "–", unit: night["score"].int != nil ? "%" : "h", tint: Dark.violet)
                Text(night["last"]["totalText"].string ?? hours.map(Fmt.hours) ?? "–").foregroundStyle(.secondary)
                Meter(share: night["score"].int.map { Double($0) / 100 } ?? min((hours ?? 0) / 8, 1), tint: Dark.violet)
            }
        }
        let load = json["exertion"]
        NavigationLink { ExertionDetail() } label: {
            DarkTile(title: "Krūvis", link: true) {
                BigNumber(load["score"].double.map { Fmt.number($0, digits: 1) } ?? "–", unit: "/10", tint: .orange)
                Text(load["label"].string ?? "").foregroundStyle(.secondary)
                Meter(share: (load["score"].double ?? 0) / 10, tint: Dark.green, marks: [load["zone"]["lo"].double, load["zone"]["hi"].double].compactMap { $0 }.map { $0 / 10 })
            }
        }
        let energy = json["energy"]
        NavigationLink { EnergyDetail() } label: {
            DarkTile(title: "Energija", link: true) {
                BigNumber((energy["net"].double ?? energy["out"].double).map { Fmt.whole($0) } ?? "–", unit: "kcal", tint: Dark.green)
                Text(energy["in"].double.map { "\(Fmt.whole($0)) gauta · \(Fmt.whole(energy["out"].double ?? 0)) išeikvota" } ?? "išeikvota šiandien")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Meter(share: min((energy["out"].double ?? 0) / 3000, 1), tint: Dark.green)
            }
        }
    }

    // MARK: The battery

    /// The battery of the server, from the HRV readings round the clock; the estimate below stands in until the server has it.
    @ViewBuilder private var battery: some View {
        let data = BatteryData(power.json)
        if let level = data.level {
            NavigationLink { BatteryDetail() } label: {
                DarkTile(title: "Baterija", link: true) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        BigNumber(String(Int(level.rounded())), unit: "", tint: BatteryData.tint(level))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(data.label).font(.subheadline.weight(.semibold))
                            Text(data.time).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }
                    Meter(share: level / 100, tint: BatteryData.tint(level))
                    BatteryLine(points: data.recent(hours: 12), typical: data.typical, sleep: data.sleep)
                        .frame(height: 150)
                        .padding(.top, 12)
                }
            }
        } else if home.json["recovery"]["today"]["score"].double != nil, !home.json["stressHourly"]["hours"].array.isEmpty {
            NavigationLink { EstimateDetail(home: home.json) } label: { EstimateTile(home: home.json, link: true) }
        }
    }

    // MARK: Health and stress

    @ViewBuilder private var health: some View {
        let markers = home.json["health"]["markers"].array
        if !markers.isEmpty {
            NavigationLink { HealthMetricsDetail() } label: {
                DarkTile(title: "Sveikata", link: true) {
                    GeometryReader { box in
                        ZStack {
                            RoundedRectangle(cornerRadius: 14).fill(Dark.green.opacity(0.28)).frame(height: box.size.height * 0.5)
                            ForEach(Array(markers.enumerated()), id: \.offset) { index, marker in
                                let out = marker["outOfRange"].bool
                                // Two deviations up or down reach the edges of the tile.
                                let shift = min(max((marker["z"].double ?? 0) / 2.4, -1), 1)
                                Image(systemName: out ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(.white, out ? Color.orange : Dark.green)
                                    .position(x: box.size.width * (CGFloat(index) + 0.5) / CGFloat(markers.count),
                                              y: box.size.height / 2 - CGFloat(shift) * box.size.height * 0.42)
                            }
                        }
                    }
                    .frame(height: 96)
                    HStack(spacing: 0) {
                        ForEach(Array(markers.enumerated()), id: \.offset) { _, marker in
                            VStack(spacing: 2) {
                                Text(marker["label"].string ?? marker["id"].string ?? "").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                                Text(marker["value"].double.map { Fmt.number($0, digits: $0 < 20 ? 1 : 0) } ?? "–").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    if let sentence = home.json["health"]["sentence"].string {
                        Text(sentence).font(.subheadline).multilineTextAlignment(.leading)
                    }
                }
            }
        }
    }

    @ViewBuilder private var stress: some View {
        let hours = home.json["stressHourly"]["hours"].array
        let last = hours.last { $0["level"].double != nil }
        if let level = last?["level"].double {
            NavigationLink { StressDetail() } label: {
                DarkTile(title: "Įtampa", link: true) {
                    BigNumber(String(Int(level.rounded())), unit: "", tint: Dark.stress(level))
                    Text(last?["h"].int.map { String(format: "%02d:00", $0) } ?? "").font(.footnote).foregroundStyle(.secondary)
                    Chart {
                        ForEach(Array(hours.enumerated()), id: \.offset) { _, hour in
                            if let h = hour["h"].int, let value = hour["level"].double {
                                BarMark(xStart: .value("Nuo", Double(h) - 0.4), xEnd: .value("Iki", Double(h) + 0.4), y: .value("Įtampa", value))
                                    .foregroundStyle(hour["sleep"].bool ? Color.blue : Dark.stress(value))
                            }
                        }
                    }
                    .chartXScale(domain: -0.5...23.5)
                    .chartYScale(domain: 0...100)
                    .chartXAxis { AxisMarks(values: [0, 6, 12, 18]) { AxisValueLabel() } }
                    .frame(height: 110)
                }
            }
        }
    }

    // MARK: The small tiles and the tasks

    @ViewBuilder private var small: some View {
        let json = home.json
        let steps = json["stepsEnergy"]
        if let today = steps["todaySteps"].double {
            NavigationLink { StepsDetail(steps: steps) } label: {
                DarkTile(title: "Žingsniai", link: true) {
                    BigNumber(Fmt.whole(today), unit: "", tint: Dark.green, size: 30)
                    Meter(share: min(today / max(steps["stepsAvg30"].double ?? 8000, 1), 1), tint: Dark.green)
                }
            }
        }
        let pair = json["hrvRhr"]
        if let hrv = pair["hrv"].double {
            NavigationLink { HealthMetricsDetail(only: "hrv") } label: {
                DarkTile(title: "HRV", link: true) {
                    BigNumber(Fmt.whole(hrv), unit: "ms", tint: hrv >= (pair["hrvBase"].double ?? 0) ? Dark.green : .orange, size: 30)
                    Text(pair["hrvBase"].double.map { "įprastai \(Fmt.whole($0))" } ?? "").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        if let rhr = pair["rhr"].double {
            NavigationLink { HealthMetricsDetail(only: "rhr") } label: {
                DarkTile(title: "Ramybės pulsas", link: true) {
                    BigNumber(Fmt.whole(rhr), unit: "k./min", tint: rhr <= (pair["rhrBase"].double ?? 999) ? Dark.green : .orange, size: 30)
                    Text(pair["rhrBase"].double.map { "įprastai \(Fmt.whole($0))" } ?? "").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        if let weight = json["weight"]["latest"]["v"].double {
            NavigationLink { WeightDetail(weight: json["weight"]) } label: {
                DarkTile(title: "Svoris", link: true) {
                    BigNumber(Fmt.number(weight, digits: 1), unit: "kg", tint: .primary, size: 30)
                    let trend = points(json["weight"]["trend"])
                    if trend.count > 2 {
                        Chart(trend) { LineMark(x: .value("Diena", $0.date), y: .value("kg", $0.value)).foregroundStyle(Dark.violet) }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .chartXAxis(.hidden)
                            .chartYAxis(.hidden)
                            .frame(height: 26)
                    }
                }
            }
        }
    }

    /// Three open tasks to tick here, in the order of the server: the main ones first.
    private var nearest: [TaskItem] {
        let open = agenda.json["items"].array.compactMap(TaskItem.init).filter { !center.hides($0.id) }
        return Array(open.prefix(3))
    }

    @ViewBuilder private var tasks: some View {
        let counts = desk.json["counts"]
        if !counts.isNull {
            DarkTile(title: "Užduotys", link: true) {
                Button {
                    model.tab = .tasks
                } label: {
                    HStack(spacing: 0) {
                        count(counts["today"].int, "šiandien", .primary)
                        count(counts["done_today"].int, "atlikta", Dark.green)
                        count(counts["overdue"].int, "vėluoja", (counts["overdue"].int ?? 0) > 0 ? .red : .primary)
                        count(counts["inbox"].int, "gautieji", .primary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Atidaro užduotis")
                ForEach(nearest) { TaskRow(item: $0) }
            }
            .onTapGesture { model.tab = .tasks }
        }
    }

    private func count(_ value: Int?, _ name: String, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value.map(String.init) ?? "–").font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The estimate of the battery, drawn while the server has no battery of its own.
struct EstimateTile: View {
    let home: JSON
    var link = false

    /// The charge through the day: the morning starts at the recovery score, every waking hour takes a little,
    /// a tense hour takes more, a workout the most. An estimate of this app, not a measurement.
    private var charge: [(hour: Int, level: Double)] {
        guard let start = home["recovery"]["today"]["score"].double else { return [] }
        var level = start
        var out: [(Int, Double)] = []
        let now = Calendar.current.component(.hour, from: Date())
        for hour in home["stressHourly"]["hours"].array {
            guard let h = hour["h"].int, h <= now else { continue }
            if !hour["sleep"].bool {
                level -= 1.2 + (hour["level"].double ?? 20) / 100 * 3.5 + (hour["workout"].bool ? 5 : 0)
            }
            out.append((h, min(max(level, 3), 100)))
        }
        return out
    }

    /// Where the charge goes by the evening if the rest of the day costs as much as the day so far.
    private func forecast(_ points: [(hour: Int, level: Double)]) -> [(hour: Int, level: Double)] {
        guard let last = points.last, last.hour < 23, let first = points.first else { return [] }
        let awake = home["stressHourly"]["hours"].array.filter { ($0["h"].int ?? 99) <= last.hour && !$0["sleep"].bool }.count
        let pace = awake > 0 ? max((first.level - last.level) / Double(awake), 1.2) : 2.5
        return (last.hour...23).map { ($0, max(last.level - pace * Double($0 - last.hour), 3)) }
    }

    var body: some View {
        let points = charge
        if let last = points.last {
            let now = last.level
            let day = home["recovery"]["today"]
            let ahead = forecast(points)
            let nights = home["stressHourly"]["hours"].array.filter { $0["sleep"].bool }.compactMap { $0["h"].int }
            let scale = LinearGradient(
                stops: [.init(color: Dark.red, location: 0), .init(color: Dark.yellow, location: 0.38), .init(color: Dark.green, location: 0.72), .init(color: Dark.green, location: 1)],
                startPoint: .bottom, endPoint: .top)
            DarkTile(title: "Baterija", link: link) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    BigNumber(String(Int(now.rounded())), unit: "%", tint: Dark.band(Int(now)))
                    BatteryShape(share: now / 100, tint: Dark.band(Int(now)))
                        .frame(width: 46, height: 22)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("ryte \(day["score"].int ?? 0) %")
                        if let evening = ahead.last?.level { Text("vakare ~\(Int(evening.rounded())) %") }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                Chart {
                    ForEach(nights, id: \.self) { hour in
                        RectangleMark(xStart: .value("Nuo", Double(hour) - 0.5), xEnd: .value("Iki", Double(hour) + 0.5), yStart: .value("0", 0), yEnd: .value("100", 100))
                            .foregroundStyle(Dark.violet.opacity(0.10))
                    }
                    ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                        AreaMark(x: .value("Valanda", Double(point.hour)), y: .value("Lygis", point.level))
                            .foregroundStyle(scale.opacity(0.22))
                            .interpolationMethod(.catmullRom)
                            .alignsMarkStylesWithPlotArea()
                        LineMark(x: .value("Valanda", Double(point.hour)), y: .value("Lygis", point.level), series: .value("Eilė", "diena"))
                            .foregroundStyle(scale)
                            .lineStyle(StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.catmullRom)
                            .alignsMarkStylesWithPlotArea()
                    }
                    ForEach(Array(ahead.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Valanda", Double(point.hour)), y: .value("Lygis", point.level), series: .value("Eilė", "prognozė"))
                            .foregroundStyle(scale.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 6]))
                            .alignsMarkStylesWithPlotArea()
                    }
                    PointMark(x: .value("Valanda", Double(last.hour)), y: .value("Lygis", now))
                        .symbolSize(420)
                        .foregroundStyle(Dark.band(Int(now)).opacity(0.25))
                    PointMark(x: .value("Valanda", Double(last.hour)), y: .value("Lygis", now))
                        .symbolSize(90)
                        .foregroundStyle(Dark.band(Int(now)))
                }
                .chartXScale(domain: -0.5...23.5)
                .chartYScale(domain: 0...100)
                .chartXAxis { AxisMarks(values: [0, 6, 12, 18]) { value in AxisValueLabel { if let hour = value.as(Double.self) { Text("\(Int(hour)):00") } } } }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0, 50, 100]) { _ in
                        AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                        AxisValueLabel().foregroundStyle(.tertiary)
                    }
                }
                .frame(height: 130)
                Text("Įvertis: ryto atsigavimas (HRV, pulsas, miegas) minus dienos įtampa ir krūvis. Punktyras: prognozė iki vakaro.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// The colours of the numbers and the charts.
enum Dark {
    /// A colour with one value for the dark look and a deeper one for the light look, so numbers stay readable on both.
    private static func pair(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    static let green = pair(light: (0.13, 0.62, 0.27), dark: (0.42, 0.90, 0.45))
    static let violet = pair(light: (0.36, 0.36, 0.86), dark: (0.55, 0.56, 0.98))
    static let yellow = pair(light: (0.85, 0.56, 0.05), dark: (0.98, 0.76, 0.25))
    static let red = pair(light: (0.86, 0.22, 0.20), dark: (0.98, 0.36, 0.33))

    static func band(_ score: Int?) -> Color {
        guard let score else { return .secondary }
        return score >= 67 ? green : score >= 34 ? yellow : red
    }

    static func stress(_ level: Double) -> Color {
        level < 25 ? .blue : level < 50 ? green : level < 75 ? .orange : .red
    }
}

/// A glass block with a small title in capitals; `link` adds the arrow of a tile that opens.
struct DarkTile<Content: View>: View {
    let title: String
    var link = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.uppercased()).font(.caption.weight(.semibold)).kerning(0.8).foregroundStyle(.secondary)
                Spacer()
                if link { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .foregroundStyle(.primary)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .glassCard(24, interactive: link)
    }
}

struct BigNumber: View {
    let text: String
    let unit: String
    let tint: Color
    var size: CGFloat = 42

    init(_ text: String, unit: String, tint: Color, size: CGFloat = 42) {
        self.text = text
        self.unit = unit
        self.tint = tint
        self.size = size
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(text).font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
            if !unit.isEmpty { Text(unit).font(.system(size: size * 0.42, weight: .semibold, design: .rounded)).opacity(0.8) }
        }
        .foregroundStyle(tint)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }
}

/// A thin bar filled to a share, with optional marks of a target zone.
struct Meter: View {
    let share: Double
    let tint: Color
    var marks: [Double] = []

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.12))
                Capsule().fill(tint).frame(width: box.size.width * CGFloat(min(max(share, 0), 1)))
                ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                    Rectangle().fill(tint).frame(width: 2, height: 14).offset(x: box.size.width * CGFloat(min(max(mark, 0), 1)))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 6)
        .padding(.top, 4)
    }
}

struct BatteryShape: View {
    let share: Double
    let tint: Color

    var body: some View {
        GeometryReader { box in
            let filled = Int((min(max(share, 0), 1) * 5).rounded(.up))
            HStack(spacing: 2) {
                HStack(spacing: 2) {
                    ForEach(0..<5, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(index < max(filled, 1) ? AnyShapeStyle(tint) : AnyShapeStyle(.primary.opacity(0.12)))
                    }
                }
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(.secondary.opacity(0.7), lineWidth: 1.5))
                Capsule().fill(.secondary.opacity(0.7)).frame(width: 3, height: box.size.height * 0.4)
            }
            .animation(.spring(duration: 0.8), value: filled)
        }
        .accessibilityHidden(true)
    }
}

/// A day with a value, for the charts.
struct DayPoint: Identifiable {
    let id: Int
    let date: Date
    let value: Double
}

/// Reads [{d, v}] of the server.
func points(_ list: JSON, value key: String = "v") -> [DayPoint] {
    list.array.enumerated().compactMap { index, row in
        guard let day = row["d"].string, let date = Day.date(day), let value = row[key].double else { return nil }
        return DayPoint(id: index, date: date, value: value)
    }
}

struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    /// How many drafts the sign-out would take away.
    @State private var unsent = 0
    @AppStorage(Look.key) private var look = Look.system

    var body: some View {
        NavigationStack {
            Form {
                Section("Išvaizda") {
                    Picker("Tema", selection: $look) {
                        ForEach(Look.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Serveris") {
                    LabeledContent("Adresas", value: model.api?.base.host() ?? "–")
                }
                Section {
                    let health = HealthSync.shared
                    if !health.available {
                        Text("Šiame įrenginyje Apple Health nėra.").foregroundStyle(.secondary)
                    } else if health.enabled {
                        LabeledContent("Būsena", value: healthText)
                        Button("Sinchronizuoti dabar") { Task { await health.sync(api: model.api, force: true) } }
                            .disabled(health.phase == .working)
                        Button("Išjungti", role: .destructive) { health.disconnect() }
                    } else {
                        Button("Prijungti Apple Health") { Task { await health.connect(api: model.api) } }
                    }
                } header: {
                    Text("Apple Health")
                } footer: {
                    Text("Programa pati nuskaito žingsnius, pulsą, HRV, miegą, svorį ir treniruotes ir nusiunčia į serverį tai, ko jame dar nėra. Maisto duomenų neliečia.")
                }
                Section {
                    Button("Atsijungti", role: .destructive) {
                        unsent = Drafts.count
                        asking = true
                    }
                } footer: {
                    Text("Atsijungus iš šio iPhone ištrinami išsaugoti duomenys. Serveryje niekas nesikeičia.")
                }
                Section("Programa") {
                    LabeledContent("Versija", value: version)
                }
            }
            .navigationTitle("Nustatymai")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Gerai") { dismiss() } }
            }
            .confirmationDialog("Atsijungti nuo serverio?", isPresented: $asking, titleVisibility: .visible) {
                Button("Atsijungti", role: .destructive) {
                    dismiss()
                    model.signOut()
                }
            } message: {
                if unsent > 0 { Text("Neišsiųstų juodraščių: \(unsent). Atsijungus jie bus ištrinti ir jų atkurti nebus galima.") }
            }
        }
    }

    private var healthText: String {
        switch HealthSync.shared.phase {
        case .off: "Išjungta"
        case .idle: "Įjungta"
        case .working: "Siunčiama…"
        case .done(let date, let rows): "\(date.formatted(date: .omitted, time: .shortened)) · naujų eilučių \(rows)"
        case .failed(let text): "Klaida: \(text)"
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}
