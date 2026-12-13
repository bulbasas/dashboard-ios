import Charts
import DashKit
import SwiftUI

/// One result of a blood test.
struct LabPoint: Identifiable, Equatable {
    let day: String
    let date: Date
    let value: Double?
    let text: String?
    let unit: String?
    let low: Double?
    let high: Double?
    let lab: String?

    var id: String { day + (lab ?? "") }

    /// -1 below the range of the laboratory, 1 above, 0 inside or unknown.
    var flag: Int {
        guard let value else { return 0 }
        if let low, value < low { return -1 }
        if let high, value > high { return 1 }
        return 0
    }

    var shown: String {
        value.map { Self.number($0) } ?? text ?? "–"
    }

    var range: String? {
        switch (low, high) {
        case (let low?, let high?): return "\(Self.number(low))–\(Self.number(high))"
        case (let low?, nil): return "nuo \(Self.number(low))"
        case (nil, let high?): return "iki \(Self.number(high))"
        default: return nil
        }
    }

    /// As many digits as the value needs, three at most.
    static func number(_ value: Double) -> String {
        let digits = abs(value) >= 100 ? 0 : abs(value) >= 10 ? 1 : 2
        var text = Fmt.number(value, digits: digits)
        if text.contains(",") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(",") { text.removeLast() }
        }
        return text
    }
}

/// All the results of one analyte, oldest first.
struct LabSeries: Identifiable, Equatable {
    let name: String
    let points: [LabPoint]

    var id: String { name }
    var last: LabPoint { points[points.count - 1] }
    var previous: LabPoint? { points.count > 1 ? points[points.count - 2] : nil }

    static func list(_ json: JSON) -> [LabSeries] {
        var groups: [String: [LabPoint]] = [:]
        var order: [String] = []
        for row in json["rows"].array {
            guard let name = row["analyte"].string, let day = row["d"].string, let date = Day.date(day) else { continue }
            if groups[name] == nil { order.append(name) }
            groups[name, default: []].append(LabPoint(day: String(day.prefix(10)), date: date, value: row["value"].double, text: row["value_text"].string,
                                                      unit: row["unit"].string, low: row["ref_low"].double, high: row["ref_high"].double, lab: row["lab"].string))
        }
        return order.compactMap { name in groups[name].map { LabSeries(name: name, points: $0.sorted { $0.day < $1.day }) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

enum LabTint {
    static func color(_ flag: Int) -> Color {
        flag == 0 ? .green : flag > 0 ? .red : .blue
    }

    static func word(_ flag: Int) -> String {
        flag == 0 ? "normoje" : flag > 0 ? "virš normos" : "žemiau normos"
    }
}

/// The blood tests: what is out of range, every analyte with its history, every visit to the laboratory.
struct LabsScreen: View {
    private enum Mode: String, CaseIterable {
        case flagged = "Už ribų", all = "Visi", dates = "Datos"
    }

    @Environment(AppModel.self) private var model
    @State private var answer = Resource()
    @State private var mode = Mode.flagged
    @State private var query = ""

    var body: some View {
        let all = LabSeries.list(answer.json)
        let flagged = all.filter { $0.last.flag != 0 }
        let wanted = (mode == .flagged ? flagged : all).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        List {
            if answer.problem != nil || (answer.json.isNull && answer.loading) {
                Freshness(resource: answer).listRowBackground(Color.clear)
            }
            if !all.isEmpty {
                Section {
                    LabsHeader(all: all, flagged: flagged.count)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    Picker("Rodinys", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                if mode == .dates {
                    dates(all)
                } else {
                    Section {
                        ForEach(wanted) { series in
                            NavigationLink {
                                LabDetail(series: series)
                            } label: {
                                LabRow(series: series)
                            }
                        }
                    } footer: {
                        if wanted.isEmpty { Text(mode == .flagged && query.isEmpty ? "Visi paskutiniai rezultatai telpa į normas." : "Nieko nerasta.") }
                    }
                }
            }
        }
        .navigationTitle("Tyrimai")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Rodiklis")
        .onChange(of: query) { _, text in
            if !text.isEmpty && mode != .all { mode = .all }
        }
        .refreshable { await answer.load("/api/labs", model: model) }
        .task { await answer.load("/api/labs", model: model) }
        .animation(.snappy, value: mode)
    }

    @ViewBuilder private func dates(_ all: [LabSeries]) -> some View {
        let days = Set(all.flatMap { $0.points.map(\.day) }).sorted(by: >)
        Section {
            ForEach(days, id: \.self) { day in
                let results = all.compactMap { series in series.points.first { $0.day == day }.map { (series, $0) } }
                let bad = results.filter { $0.1.flag != 0 }.count
                NavigationLink {
                    LabDay(day: day, results: results)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Day.date(day)?.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "lt_LT"))) ?? day)
                            Text("\(results.count) rodikliai").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if bad > 0 {
                            Text("\(bad) už ribų").font(.footnote.weight(.semibold)).foregroundStyle(.red)
                        } else {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
            }
        }
    }
}

private struct LabsHeader: View {
    let all: [LabSeries]
    let flagged: Int

    var body: some View {
        let fine = all.count - flagged
        let last = all.map(\.last.day).max() ?? ""
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Color.red.opacity(flagged > 0 ? 0.25 : 0), lineWidth: 10)
                Circle().stroke(.quaternary, lineWidth: flagged > 0 ? 0 : 10)
                Circle()
                    .trim(from: 0, to: all.isEmpty ? 0 : CGFloat(fine) / CGFloat(all.count))
                    .stroke(Color.green, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(fine)").font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
            }
            .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                Text(flagged == 0 ? "Viskas normoje" : "\(flagged) už normos ribų").font(.title3.weight(.semibold))
                Text("\(fine) iš \(all.count) rodiklių normoje").font(.subheadline).foregroundStyle(.secondary)
                if !last.isEmpty { Text("Paskutinis tyrimas \(last)").font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Where the value sits against the range of the laboratory.
struct RangeBar: View {
    let point: LabPoint

    var body: some View {
        GeometryReader { box in
            let spot = Self.place(point)
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(Color.green.opacity(0.45))
                    .frame(width: box.size.width * (spot.to - spot.from))
                    .offset(x: box.size.width * spot.from)
                Circle()
                    .fill(LabTint.color(point.flag))
                    .overlay(Circle().stroke(.background, lineWidth: 2))
                    .frame(width: 12, height: 12)
                    .offset(x: (box.size.width - 12) * spot.value)
            }
        }
        .frame(height: 12)
    }

    /// The green zone and the value as shares of the bar. A range open on one side takes the half of the bar on that side.
    static func place(_ point: LabPoint) -> (from: CGFloat, to: CGFloat, value: CGFloat) {
        guard let value = point.value else { return (0, 0, 0.5) }
        switch (point.low, point.high) {
        case (let low?, let high?) where high > low:
            let span = high - low
            return (0.25, 0.75, CGFloat(min(max((value - (low - span / 2)) / (span * 2), 0), 1)))
        case (let low?, nil):
            let span = max(abs(low), 0.0001)
            return (0.5, 1, CGFloat(min(max(0.5 + (value - low) / (span * 2), 0), 1)))
        case (nil, let high?):
            let span = max(abs(high), 0.0001)
            return (0, 0.5, CGFloat(min(max(0.5 + (value - high) / (span * 2), 0), 1)))
        default:
            return (0, 0, 0.5)
        }
    }
}

private struct LabRow: View {
    let series: LabSeries

    var body: some View {
        let last = series.last
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(series.name).lineLimit(2)
                Spacer()
                if let before = series.previous?.value, let now = last.value, before != now {
                    Image(systemName: now > before ? "arrow.up.right" : "arrow.down.right").font(.caption).foregroundStyle(.secondary)
                }
                Text(last.shown).font(.headline).monospacedDigit().foregroundStyle(last.flag == 0 ? Color.primary : LabTint.color(last.flag))
                if let unit = last.unit { Text(unit).font(.caption).foregroundStyle(.secondary) }
            }
            if last.value != nil && last.range != nil { RangeBar(point: last) }
            HStack {
                Text(last.range.map { "norma \($0)" } ?? "")
                Spacer()
                Text(last.day + (series.points.count > 1 ? " · \(series.points.count) kartai" : ""))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// One analyte: a chart to run a finger along, the range as a band, every result below.
private struct LabDetail: View {
    let series: LabSeries
    @State private var picked: Date?

    private var chosen: LabPoint {
        guard let picked else { return series.last }
        return series.points.min { abs($0.date.timeIntervalSince(picked)) < abs($1.date.timeIntervalSince(picked)) } ?? series.last
    }

    var body: some View {
        let point = chosen
        let numbers = series.points.filter { $0.value != nil }
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(point.shown)
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(point.flag == 0 ? Color.primary : LabTint.color(point.flag))
                            .contentTransition(.numericText())
                        if let unit = point.unit { Text(unit).foregroundStyle(.secondary) }
                        Spacer()
                        Text(LabTint.word(point.flag))
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(LabTint.color(point.flag).opacity(0.15), in: Capsule())
                            .foregroundStyle(LabTint.color(point.flag))
                    }
                    Text([point.day, point.range.map { "norma \($0)" }, point.lab].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if point.value != nil && point.range != nil { RangeBar(point: point) }
                    if numbers.count > 1 { chart(numbers, point) }
                }
                .padding(.vertical, 6)
                .sensoryFeedback(.selection, trigger: point.day)
            } footer: {
                if numbers.count > 1 { Text("Vesk pirštu per grafiką – matysi kiekvieną tyrimą. Žalia juosta – laboratorijos norma.") }
            }
            if let first = numbers.first?.value, let last = numbers.last?.value, numbers.count > 1 {
                Section("Pokytis") {
                    LabeledContent("Nuo pirmo tyrimo", value: Self.change(last - first, first))
                    if let before = numbers[numbers.count - 2].value {
                        LabeledContent("Nuo ankstesnio", value: Self.change(last - before, before))
                    }
                    LabeledContent("Mažiausia / didžiausia", value: "\(LabPoint.number(numbers.compactMap(\.value).min() ?? 0)) / \(LabPoint.number(numbers.compactMap(\.value).max() ?? 0))")
                }
            }
            Section("Visi rezultatai") {
                ForEach(series.points.reversed()) { item in
                    Button {
                        withAnimation(.snappy) { picked = item.date }
                    } label: {
                        HStack {
                            Circle().fill(LabTint.color(item.flag)).frame(width: 8, height: 8)
                            Text(item.day).monospacedDigit()
                            Spacer()
                            Text(item.shown + (item.unit.map { " \($0)" } ?? "")).monospacedDigit()
                                .foregroundStyle(item.flag == 0 ? Color.primary : LabTint.color(item.flag))
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(item.day == point.day ? Theme.accent.opacity(0.10) : nil)
                }
            }
        }
        .navigationTitle(series.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chart(_ numbers: [LabPoint], _ point: LabPoint) -> some View {
        let values = numbers.compactMap(\.value) + [point.low, point.high].compactMap { $0 }
        let bottom = values.min() ?? 0, top = values.max() ?? 1
        let pad = max((top - bottom) * 0.15, abs(top) * 0.02, 0.0001)
        return Chart {
            if let low = point.low ?? series.last.low, let high = point.high ?? series.last.high {
                RectangleMark(yStart: .value("Nuo", low), yEnd: .value("Iki", high)).foregroundStyle(Color.green.opacity(0.14))
            } else if let low = point.low ?? series.last.low {
                RuleMark(y: .value("Nuo", low)).foregroundStyle(Color.green.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            } else if let high = point.high ?? series.last.high {
                RuleMark(y: .value("Iki", high)).foregroundStyle(Color.green.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            ForEach(numbers) { item in
                LineMark(x: .value("Data", item.date), y: .value("Reikšmė", item.value ?? 0))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Theme.accent)
                PointMark(x: .value("Data", item.date), y: .value("Reikšmė", item.value ?? 0))
                    .foregroundStyle(LabTint.color(item.flag))
                    .symbolSize(item.day == point.day ? 140 : 50)
            }
            if point.value != nil {
                RuleMark(x: .value("Data", point.date)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartYScale(domain: (bottom - pad)...(top + pad))
        .chartXSelection(value: $picked)
        .frame(height: 220)
    }

    private static func change(_ delta: Double, _ base: Double) -> String {
        let sign = delta > 0 ? "+" : delta < 0 ? "−" : ""
        let percent = base != 0 ? " (\(sign)\(Fmt.number(abs(delta / base * 100), digits: 0)) %)" : ""
        return sign + LabPoint.number(abs(delta)) + percent
    }
}

/// One visit to the laboratory: what was out of range first.
private struct LabDay: View {
    let day: String
    let results: [(LabSeries, LabPoint)]

    var body: some View {
        let bad = results.filter { $0.1.flag != 0 }
        let fine = results.filter { $0.1.flag == 0 }
        List {
            if !bad.isEmpty { section("Už normos ribų", bad) }
            section(bad.isEmpty ? "Rezultatai" : "Normoje", fine)
        }
        .navigationTitle(day)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func section(_ title: String, _ list: [(LabSeries, LabPoint)]) -> some View {
        if !list.isEmpty {
            Section(title) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, result in
                    NavigationLink {
                        LabDetail(series: result.0)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(result.0.name).lineLimit(2)
                                Spacer()
                                Text(result.1.shown).font(.headline).monospacedDigit()
                                    .foregroundStyle(result.1.flag == 0 ? Color.primary : LabTint.color(result.1.flag))
                                if let unit = result.1.unit { Text(unit).font(.caption).foregroundStyle(.secondary) }
                            }
                            if result.1.value != nil && result.1.range != nil { RangeBar(point: result.1) }
                            if let range = result.1.range { Text("norma \(range)").font(.caption).foregroundStyle(.secondary) }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }
}
