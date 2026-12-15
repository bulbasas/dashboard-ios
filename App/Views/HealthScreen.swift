import Charts
import DashKit
import SwiftUI

struct HealthScreen: View {
    @Environment(AppModel.self) private var model
    @State private var sleep = Resource()
    @State private var metrics = Resource()
    @State private var workouts = Resource()
    @State private var labs = Resource()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Freshness(resource: metrics)
                    if !labs.json.isNull { labsCard }
                    if !sleep.json.isNull { sleepCard }
                    if !metrics.json["metrics"].array.isEmpty { ScalePicker() }
                    ForEach(Array(metrics.json["metrics"].array.enumerated()), id: \.offset) { _, metric in
                        MetricCard(metric: metric)
                    }
                    if !workouts.json.isNull { workoutsCard }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .page()
            .navigationTitle("Sveikata")
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private func load() async {
        async let a: Void = sleep.load("/api/d/sleep", model: model)
        async let b: Void = metrics.load("/api/d/health", model: model)
        async let c: Void = workouts.load("/api/workouts", model: model)
        async let d: Void = labs.load("/api/labs", model: model)
        _ = await (a, b, c, d)
    }

    private var labsCard: some View {
        let flagged = labs.json["flagged"].array.count
        let last = labs.json["dates"].array.compactMap { $0.string }.max()
        return NavigationLink {
            LabsScreen()
        } label: {
            Card(title: "Tyrimai", symbol: "testtube.2", tint: .red) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(flagged == 0 ? "Viskas normoje" : "\(flagged) už normos ribų")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(flagged == 0 ? Color.primary : Color.red)
                        Text("\(labs.json["analytes"].array.count) rodikliai" + (last.map { " · paskutinis \($0)" } ?? ""))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var sleepCard: some View {
        NavigationLink { SleepDetail(json: sleep.json) } label: { night }.buttonStyle(.plain)
    }

    private var workoutsCard: some View {
        NavigationLink { WorkoutsDetail(json: workouts.json) } label: { training }.buttonStyle(.plain)
    }

    /// The arrow of a card that opens, at the end of its first row.
    private var arrow: some View {
        Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
    }

    @ViewBuilder private var night: some View {
        let json = sleep.json
        Card(title: "Miegas", symbol: "moon.fill", tint: .indigo) {
            HStack(spacing: 18) {
                ScoreRing(score: json["score"].int, size: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text(json["last"]["totalText"].string ?? json["last"]["total"].double.map(Fmt.hours) ?? "–")
                        .font(.title2.weight(.semibold))
                    if let bed = json["last"]["bed"].string, let wake = json["last"]["wake"].string {
                        Text("\(bed)–\(wake)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    if let quality = json["quality"].string { Text(quality).font(.subheadline) }
                }
                Spacer(minLength: 0)
                arrow
            }
            if let summary = json["summary"].string {
                Text(summary).font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(json["phases"].array.enumerated()), id: \.offset) { _, phase in
                HStack {
                    Text(phase["label"].string ?? "")
                    Spacer()
                    Text(phase["text"].string ?? phase["hours"].double.map(Fmt.hours) ?? "").monospacedDigit()
                    Text(phase["pct"].int.map { "\($0) %" } ?? "").foregroundStyle(.secondary).monospacedDigit().frame(width: 48, alignment: .trailing)
                }
                .font(.subheadline)
            }
            let nights = points(json["nights"], value: "total")
            if nights.count > 2 {
                Chart {
                    ForEach(nights) { night in
                        BarMark(x: .value("Naktis", night.date, unit: .day), y: .value("Valandos", night.value))
                            .foregroundStyle(Color.indigo.opacity(0.75))
                    }
                    if let goal = json["goalH"].double {
                        RuleMark(y: .value("Tikslas", goal)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .frame(height: 110)
                .accessibilityLabel("Miegas per 14 naktų")
            }
        }
    }

    @ViewBuilder private var training: some View {
        let json = workouts.json
        Card(title: "Treniruotės", symbol: "figure.run", tint: .orange) {
            HStack(spacing: 18) {
                fact(json["week"]["cardioMin"].int.map { "\($0)" }, "kardio min. šią sav." + (json["week"]["cardioGoal"].int.map { " iš \($0)" } ?? ""))
                fact(json["week"]["strengthDays"].int.map { "\($0)" }, "jėgos dienos" + (json["week"]["strengthGoal"].int.map { " iš \($0)" } ?? ""))
                fact(json["thisMonthN"].int.map { "\($0)" }, "šį mėnesį")
                arrow
            }
            ForEach(Array(json["workouts"].array.prefix(8).enumerated()), id: \.offset) { _, workout in
                Divider()
                WorkoutRow(workout: workout)
            }
        }
    }

    private func fact(_ value: String?, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "–").font(.title3.weight(.semibold)).monospacedDigit()
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One workout: what and when, how long, how far, how hard.
struct WorkoutRow: View {
    let workout: JSON

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(workout["name"].string ?? workout["typeLt"].string ?? workout["type"].string ?? "Treniruotė").multilineTextAlignment(.leading)
                Text([workout["d"].string, workout["time"].string].compactMap { $0 }.joined(separator: " "))
                    .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Text(details).font(.footnote).foregroundStyle(.secondary).monospacedDigit().multilineTextAlignment(.trailing)
        }
    }

    private var details: String {
        var parts: [String] = []
        if let minutes = workout["minutes"].int { parts.append(Fmt.minutes(minutes)) }
        if let km = workout["km"].double, km > 0 { parts.append(Fmt.number(km, digits: 1) + " km") }
        if let hr = workout["hr"].int { parts.append("♥ \(hr)") }
        return parts.joined(separator: " · ")
    }
}

/// How the days of a chart fold: each day, the average of a week, the average of a month.
enum ChartScale: String, CaseIterable, Identifiable {
    case day, week, month

    var id: String { rawValue }

    var name: String {
        switch self {
        case .day: return "Diena"
        case .week: return "Savaitė"
        case .month: return "Mėnuo"
        }
    }

    /// The stretch of time that fits the chart at once; the rest is reached by dragging.
    var window: TimeInterval {
        switch self {
        case .day: return 14 * 86_400
        case .week: return 12 * 7 * 86_400
        case .month: return 186 * 86_400
        }
    }

    var closer: ChartScale { self == .month ? .week : .day }
    var wider: ChartScale { self == .day ? .week : .month }

    func fold(_ days: [DayPoint]) -> [DayPoint] {
        guard self != .day else { return days }
        let calendar = Calendar(identifier: .iso8601)
        var sums: [Date: (Double, Int)] = [:]
        for point in days {
            let start = calendar.dateInterval(of: self == .week ? .weekOfYear : .month, for: point.date)?.start ?? point.date
            let old = sums[start] ?? (0, 0)
            sums[start] = (old.0 + point.value, old.1 + 1)
        }
        return sums.keys.sorted().enumerated().map { index, start in
            DayPoint(id: index, date: start, value: sums[start]!.0 / Double(sums[start]!.1))
        }
    }
}

/// The choice of the scale, one for every chart of health.
struct ScalePicker: View {
    @AppStorage("health.scale") private var scale = ChartScale.day

    var body: some View {
        Picker("Mastelis", selection: $scale) {
            ForEach(ChartScale.allCases) { Text($0.name).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// One marker with its half year: the last value, the usual one and a line to drag along and to pinch.
struct MetricCard: View {
    let metric: JSON
    @AppStorage("health.scale") private var scale = ChartScale.day
    /// The left edge of what the chart shows.
    @State private var position = Date.distantPast

    private static let lt = Locale(identifier: "lt_LT")

    var body: some View {
        let digits = metric["digits"].int ?? 0
        let out = metric["out"].bool
        Card(title: metric["label"].string ?? metric["id"].string ?? "", symbol: symbol, tint: out ? .orange : Theme.accent) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(metric["latest"]["v"].double.map { Fmt.number($0, digits: digits) } ?? "–")
                    .font(.title2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(out ? Color.orange : Color.primary)
                Text(metric["unit"].string ?? "").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if let usual = metric["baseline"].double {
                    Text("įprastai \(Fmt.number(usual, digits: digits))").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            let series = scale.fold(points(metric["series"]))
            if series.count > 2, let newest = series.last {
                let shown = series.filter { $0.date >= position && $0.date <= position.addingTimeInterval(scale.window) }
                if let from = shown.first, let to = shown.last {
                    HStack {
                        Text("vid. \(Fmt.number(shown.map(\.value).reduce(0, +) / Double(shown.count), digits: digits))").monospacedDigit()
                        Spacer()
                        Text(from.date.formatted(.dateTime.day().month(.abbreviated).locale(Self.lt)) + " – " + to.date.formatted(.dateTime.day().month(.abbreviated).locale(Self.lt)))
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                Chart {
                    ForEach(series) { point in
                        LineMark(x: .value("Diena", point.date), y: .value("Reikšmė", point.value))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(Theme.accent)
                        if scale != .day {
                            PointMark(x: .value("Diena", point.date), y: .value("Reikšmė", point.value))
                                .symbolSize(36)
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    if let usual = metric["baseline"].double {
                        RuleMark(y: .value("Įprastai", usual)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: scale.window)
                .chartScrollPosition(x: $position)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: scale == .day ? .dateTime.day().month(.abbreviated).locale(Self.lt) : .dateTime.month(.abbreviated).locale(Self.lt))
                    }
                }
                .frame(height: 130)
                .id(scale)
                .simultaneousGesture(MagnifyGesture().onEnded { value in
                    if value.magnification > 1.2 { withAnimation { scale = scale.closer } }
                    if value.magnification < 0.83 { withAnimation { scale = scale.wider } }
                })
                .onChange(of: scale, initial: true) {
                    position = newest.date.addingTimeInterval(86_400 - scale.window)
                }
                .accessibilityLabel("Pusės metų kreivė")
            }
        }
    }

    private var symbol: String {
        switch metric["id"].string {
        case "hrv": return "waveform.path.ecg"
        case "rhr": return "heart.fill"
        case "resp": return "lungs.fill"
        case "spo2": return "drop.fill"
        case "temp": return "thermometer.medium"
        default: return "chart.xyaxis.line"
        }
    }
}
