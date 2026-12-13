import Charts
import DashKit
import SwiftUI

/// One reading of the battery: the level the server worked out at the time of an HRV measurement.
struct Charge: Identifiable {
    let id: Int
    let date: Date
    let level: Double
}

/// The answer of /api/d/battery, read once.
struct BatteryData {
    let level: Double?
    let label: String
    let time: String
    let text: String
    let method: String
    let points: [Charge]
    let typical: ClosedRange<Double>?
    let sleep: [(start: Date, end: Date)]
    let days: [DayPoint]

    private static let stamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    init(_ json: JSON) {
        let latest = json["latest"]
        level = latest["level"].double
        label = latest["label"].string ?? "Baterija"
        time = latest["time"].string ?? ""
        text = latest["text"].string ?? ""
        method = json["method"].string ?? ""
        points = json["curve"].array.enumerated().compactMap { index, row in
            guard let text = row["t"].string, let date = Self.stamp.date(from: text), let level = row["level"].double else { return nil }
            return Charge(id: index, date: date, level: level)
        }
        if let lo = json["typical"]["lo"].double, let hi = json["typical"]["hi"].double, hi > lo { typical = lo...hi } else { typical = nil }
        sleep = json["sleep"].array.compactMap { row in
            guard let a = row["start"].string.flatMap(Self.stamp.date), let b = row["end"].string.flatMap(Self.stamp.date), b > a else { return nil }
            return (a, b)
        }
        days = dayPoints(json["days"])
    }

    /// The readings of the last hours before the newest one.
    func recent(hours: Double) -> [Charge] {
        guard let last = points.last else { return [] }
        return points.filter { $0.date >= last.date.addingTimeInterval(-hours * 3600) }
    }

    static func tint(_ level: Double) -> Color {
        level >= 55 ? Dark.green : level >= 35 ? Dark.yellow : Dark.red
    }
}

private func dayPoints(_ list: JSON) -> [DayPoint] { points(list, value: "avg") }

/// The line of the battery: coloured by the level, the usual range behind it, the sleep marked, the newest reading glowing.
struct BatteryLine: View {
    let points: [Charge]
    var typical: ClosedRange<Double>?
    var sleep: [(start: Date, end: Date)] = []
    var hours = true
    var glow = true

    var body: some View {
        if let first = points.first, let last = points.last {
            let values = points.map(\.level) + [typical?.lowerBound, typical?.upperBound].compactMap { $0 }
            let low = max(((values.min() ?? 0) - 6) / 10, 0).rounded(.down) * 10
            let high = min(((values.max() ?? 100) + 6) / 10, 10).rounded(.up) * 10
            let top = max(high, low + 20)
            let span = top - low
            let at: (Double) -> Double = { min(max(($0 - low) / span, 0), 1) }
            let scale = LinearGradient(
                stops: [.init(color: Dark.red, location: 0), .init(color: Dark.red, location: at(32)), .init(color: Dark.yellow, location: at(38)),
                        .init(color: Dark.yellow, location: at(52)), .init(color: Dark.green, location: at(58)), .init(color: Dark.green, location: 1)],
                startPoint: .bottom, endPoint: .top)
            let nights = sleep.compactMap { night -> (start: Date, end: Date)? in
                let a = max(night.start, first.date), b = min(night.end, last.date)
                return b > a ? (a, b) : nil
            }
            Chart {
                if let typical {
                    RectangleMark(xStart: .value("Nuo", first.date), xEnd: .value("Iki", last.date), yStart: .value("Žemiausia", typical.lowerBound), yEnd: .value("Aukščiausia", typical.upperBound))
                        .foregroundStyle(.primary.opacity(0.10))
                }
                ForEach(Array(nights.enumerated()), id: \.offset) { index, night in
                    RectangleMark(xStart: .value("Nuo", night.start), xEnd: .value("Iki", night.end), yStart: .value("Apačia", low), yEnd: .value("Viršus", top))
                        .foregroundStyle(.primary.opacity(0.07))
                    RuleMark(xStart: .value("Nuo", night.start), xEnd: .value("Iki", night.end), y: .value("Viršus", top))
                        .foregroundStyle(.blue)
                        .lineStyle(StrokeStyle(lineWidth: 3))
                        .annotation(position: .top, alignment: .center, spacing: 2) {
                            if index == nights.count - 1 { Image(systemName: "moon.fill").font(.caption) }
                        }
                }
                ForEach(points) { point in
                    LineMark(x: .value("Laikas", point.date), y: .value("Lygis", point.level))
                        .foregroundStyle(scale)
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                        .alignsMarkStylesWithPlotArea()
                }
                if glow {
                    PointMark(x: .value("Laikas", last.date), y: .value("Lygis", last.level))
                        .symbolSize(380)
                        .foregroundStyle(BatteryData.tint(last.level).opacity(0.28))
                    PointMark(x: .value("Laikas", last.date), y: .value("Lygis", last.level))
                        .symbolSize(70)
                        .foregroundStyle(BatteryData.tint(last.level))
                }
            }
            .chartYScale(domain: low...top)
            .chartXScale(domain: first.date...max(last.date, first.date.addingTimeInterval(3600)))
            .chartYAxis {
                AxisMarks(position: .leading, values: .stride(by: span > 50 ? 20 : 10)) { _ in
                    AxisGridLine().foregroundStyle(.primary.opacity(0.10))
                    AxisValueLabel().foregroundStyle(.secondary)
                }
            }
            .chartXAxis {
                if hours {
                    AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3])).foregroundStyle(.primary.opacity(0.18))
                        AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .omitted)))
                    }
                } else {
                    AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3])).foregroundStyle(.primary.opacity(0.18))
                        AxisValueLabel(format: .dateTime.day().month(.defaultDigits))
                    }
                }
            }
        }
    }
}

/// A small mark of the usual range under a chart.
private struct TypicalLegend: View {
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.16)).frame(width: 22, height: 10)
            Text("Įprastas diapazonas").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The battery through the last hours, the last weeks, and its daily averages.
struct BatteryDetail: View {
    @Environment(AppModel.self) private var model
    @State private var answer = Resource()
    @State private var span = 7
    @State private var bars = 7

    var body: some View {
        let data = BatteryData(answer.json)
        ScrollView {
            VStack(spacing: 12) {
                Freshness(resource: answer)
                if let level = data.level {
                    DarkTile(title: data.label) {
                        HStack(alignment: .firstTextBaseline) {
                            BigNumber(String(Int(level.rounded())), unit: "", tint: BatteryData.tint(level), size: 60)
                            Spacer()
                            Text(data.time).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Meter(share: level / 100, tint: BatteryData.tint(level))
                        if !data.text.isEmpty { Text(data.text).font(.body).padding(.top, 6) }
                        BatteryLine(points: data.recent(hours: 12), typical: data.typical, sleep: data.sleep)
                            .frame(height: 190)
                            .padding(.top, 14)
                        TypicalLegend()
                    }
                    let since = Date().addingTimeInterval(-Double(span) * 86_400)
                    DarkTile(title: "Paskutinės \(span) dienos") {
                        periods($span)
                        BatteryLine(points: data.points.filter { $0.date >= since }, typical: data.typical, hours: false)
                            .frame(height: 200)
                            .padding(.top, 6)
                        TypicalLegend()
                    }
                    let days = Array(data.days.suffix(bars))
                    if let newest = days.last {
                        DarkTile(title: "Dienos vidurkis") {
                            HStack(spacing: 28) {
                                fact("Paskutinė", newest.value)
                                fact("Vidurkis", days.map(\.value).reduce(0, +) / Double(days.count))
                            }
                            periods($bars)
                            Chart(days) { day in
                                BarMark(x: .value("Diena", day.date, unit: .day), y: .value("Lygis", day.value))
                                    .foregroundStyle(BatteryData.tint(day.value))
                                    .cornerRadius(bars == 7 ? 5 : 2)
                                    .annotation(position: .top, spacing: 2) {
                                        if bars == 7 { Text(Fmt.whole(day.value)).font(.caption2).foregroundStyle(.secondary) }
                                    }
                            }
                            .chartYScale(domain: 0...100)
                            .chartYAxis { AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { _ in
                                AxisGridLine().foregroundStyle(.primary.opacity(0.10))
                                AxisValueLabel().foregroundStyle(.secondary)
                            } }
                            .chartXAxis {
                                AxisMarks(values: .stride(by: .day, count: bars == 7 ? 1 : bars == 30 ? 7 : 14)) { _ in
                                    AxisValueLabel(format: bars == 7 ? .dateTime.weekday(.abbreviated).locale(Locale(identifier: "lt_LT")) : .dateTime.day().month(.defaultDigits), centered: true)
                                }
                            }
                            .frame(height: 200)
                        }
                    }
                    DarkTile(title: "Kaip skaičiuojama") {
                        Text(data.method).font(.subheadline)
                        Text("Lygis keičiasi tik atsiradus naujam HRV matavimui laikrodyje. Naują matavimą galima sukelti „Breathe“ seansu programoje „Mindfulness“. Tai šios programos įvertis, ne medicininis matavimas.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else if !answer.loading {
                    ContentUnavailableView("Baterijos duomenų dar nėra", systemImage: "battery.25percent", description: Text(answer.problem ?? "Reikia bent kelių dienų HRV matavimų."))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .page()
        .navigationTitle("Baterija")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await answer.load("/api/d/battery", model: model) }
        .task { await answer.load("/api/d/battery", model: model) }
    }

    private func periods(_ value: Binding<Int>) -> some View {
        Picker("Laikotarpis", selection: value) {
            ForEach([7, 30, 60], id: \.self) { Text("\($0) d.").tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private func fact(_ name: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(Fmt.whole(value)).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
        }
    }
}
