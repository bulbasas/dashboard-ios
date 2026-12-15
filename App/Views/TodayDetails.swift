import Charts
import DashKit
import SwiftUI

/// The frame of every page behind a tile of the first page.
private struct DetailPage<Content: View>: View {
    let title: String
    var resource: Resource?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let resource { Freshness(resource: resource) }
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .page()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A row "name ... value" inside a dark tile.
private struct Line: View {
    let name: String
    let value: String
    var tint: Color = .primary

    var body: some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(tint)
        }
        .font(.subheadline)
    }
}

/// Recovery: thirty days to run a finger along, and what the score of today is made of.
struct RecoveryDetail: View {
    let recovery: JSON
    @State private var picked: Date?

    var body: some View {
        let trend = points(recovery["trend"])
        let day = recovery["today"]
        let chosen = picked.flatMap { date in trend.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
        let score = chosen.map { Int($0.value) } ?? day["score"].int
        DetailPage(title: "Atsigavimas") {
            DarkTile(title: chosen.map { Day.string($0.date) } ?? "Šiandien") {
                BigNumber(score.map(String.init) ?? "–", unit: "%", tint: Dark.band(score), size: 56)
                Text(score.map { RecoveryBand(score: $0).name } ?? "").foregroundStyle(.secondary)
                if trend.count > 2 {
                    Chart {
                        ForEach(trend) { point in
                            BarMark(x: .value("Diena", point.date, unit: .day), y: .value("Balas", point.value))
                                .foregroundStyle(Dark.band(Int(point.value)).opacity(chosen == nil || chosen?.id == point.id ? 1 : 0.35))
                        }
                    }
                    .chartYScale(domain: 0...100)
                    .chartXSelection(value: $picked)
                    .frame(height: 180)
                    .sensoryFeedback(.selection, trigger: chosen?.id)
                }
            }
            DarkTile(title: "Iš ko susideda") {
                part("HRV", day["hrvScore"].double, day["hrv"].double.map { "\(Fmt.whole($0)) ms" }, day["hrvBase"].double.map { "įprastai \(Fmt.whole($0))" }, "50 %")
                part("Ramybės pulsas", day["rhrScore"].double, day["rhr"].double.map { "\(Fmt.whole($0)) k./min" }, day["rhrBase"].double.map { "įprastai \(Fmt.whole($0))" }, "25 %")
                part("Miegas", day["sleepScore"].double, day["sleep"].double.map(Fmt.hours), nil, "25 %")
                if day["thin"].bool {
                    Text("Duomenų dar mažai (\(day["baseDays"].int ?? 0) d.), balas apytikslis.").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    @ViewBuilder private func part(_ name: String, _ score: Double?, _ value: String?, _ usual: String?, _ weight: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).font(.subheadline.weight(.semibold))
                Text(weight).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text([value, usual].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Meter(share: (score ?? 0) / 100, tint: Dark.band(score.map { Int($0) }))
        }
        .padding(.vertical, 4)
    }
}

struct SleepDetail: View {
    @Environment(AppModel.self) private var model
    let json: JSON

    var body: some View {
        DetailPage(title: "Miegas") {
            DarkTile(title: "Paskutinė naktis") {
                BigNumber(json["score"].int.map(String.init) ?? "–", unit: "%", tint: Dark.violet, size: 56)
                Text([json["last"]["totalText"].string, json["quality"].string].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                if let bed = json["last"]["bed"].string, let wake = json["last"]["wake"].string { Line(name: "Lovoje", value: "\(bed)–\(wake)") }
                if let goal = json["goalText"].string { Line(name: "Tikslas", value: goal) }
                if let summary = json["summary"].string { Text(summary).font(.subheadline) }
            }
            let phases = json["phases"].array
            if !phases.isEmpty {
                DarkTile(title: "Fazės") {
                    ForEach(Array(phases.enumerated()), id: \.offset) { _, phase in
                        VStack(alignment: .leading, spacing: 2) {
                            Line(name: phase["label"].string ?? "", value: [phase["text"].string, phase["pct"].double.map { "\(Fmt.whole($0)) %" }].compactMap { $0 }.joined(separator: " · "))
                            Meter(share: (phase["pct"].double ?? 0) / 100, tint: Dark.violet)
                        }
                    }
                }
            }
            let nights = points(json["nights"], value: "total")
            if nights.count > 2 {
                DarkTile(title: "Naktys") {
                    Chart(nights) { night in
                        BarMark(x: .value("Diena", night.date, unit: .day), y: .value("Valandos", night.value)).foregroundStyle(Dark.violet)
                    }
                    .frame(height: 140)
                }
            }
        }
    }
}

struct ExertionDetail: View {
    @Environment(AppModel.self) private var model
    @State private var answer = Resource()

    var body: some View {
        let json = answer.json
        DetailPage(title: "Krūvis", resource: answer) {
            if !json.isNull {
                DarkTile(title: "Šiandien") {
                    BigNumber(json["score"].double.map { Fmt.number($0, digits: 1) } ?? "–", unit: "/10", tint: .orange, size: 56)
                    Text(json["label"].string ?? "").foregroundStyle(.secondary)
                    Meter(share: (json["score"].double ?? 0) / 10, tint: Dark.green, marks: [json["zone"]["lo"].double, json["zone"]["hi"].double].compactMap { $0 }.map { $0 / 10 })
                    if let lo = json["zone"]["lo"].double, let hi = json["zone"]["hi"].double {
                        Line(name: "Tinkama zona pagal atsigavimą", value: "\(Fmt.number(lo, digits: 1))–\(Fmt.number(hi, digits: 1))", tint: Dark.green)
                    }
                    Line(name: "Šiandienos krūvis / 30 d. vidurkis", value: "\(Fmt.whole(json["todayLoad"].double ?? 0)) / \(Fmt.whole(json["mean30"].double ?? 0))")
                }
                let days = json["days7"].array
                if !days.isEmpty {
                    DarkTile(title: "Savaitė") {
                        Chart {
                            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                                BarMark(x: .value("Diena", day["dow"].string ?? day["d"].string ?? ""), y: .value("Krūvis", day["load"].double ?? 0))
                                    .foregroundStyle(day["today"].bool ? Color.orange : Dark.green)
                            }
                        }
                        .frame(height: 140)
                    }
                }
                let workouts = json["workouts"].array
                if !workouts.isEmpty {
                    DarkTile(title: "Treniruotės") {
                        ForEach(Array(workouts.enumerated()), id: \.offset) { _, workout in
                            Line(name: [workout["d"].string, workout["type"].string].compactMap { $0 }.joined(separator: " · "),
                                 value: [workout["minutes"].int.map { Fmt.minutes($0) }, workout["hr"].int.map { "\($0) k./min" }].compactMap { $0 }.joined(separator: " · "))
                        }
                    }
                }
            }
        }
        .task { await answer.load("/api/d/exertion", model: model) }
    }
}

struct EnergyDetail: View {
    @Environment(AppModel.self) private var model
    @State private var answer = Resource()

    var body: some View {
        let json = answer.json
        DetailPage(title: "Energija", resource: answer) {
            if !json.isNull {
                DarkTile(title: "Šiandien") {
                    BigNumber(Fmt.whole(json["net"].double ?? json["burned"].double ?? 0), unit: "kcal", tint: Dark.green, size: 56)
                    Text(json["net"].double != nil ? "balansas" : "išeikvota").foregroundStyle(.secondary)
                    Line(name: "Aktyvi", value: Fmt.whole(json["active"].double ?? 0))
                    Line(name: "Ramybės", value: Fmt.whole(json["basal"].double ?? 0))
                    if let eaten = json["consumed"].double { Line(name: "Gauta", value: Fmt.whole(eaten)) }
                }
                let days = json["days"].array
                if !days.isEmpty {
                    DarkTile(title: "7 dienos") {
                        Chart {
                            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                                let name = String((day["d"].string ?? "").suffix(5))
                                BarMark(x: .value("Diena", name), y: .value("Ramybės", day["basal"].double ?? 0)).foregroundStyle(Dark.violet)
                                BarMark(x: .value("Diena", name), y: .value("Aktyvi", day["active"].double ?? 0)).foregroundStyle(Dark.green)
                            }
                        }
                        .frame(height: 160)
                    }
                }
            }
        }
        .task { await answer.load("/api/d/energy", model: model) }
    }
}

struct StressDetail: View {
    @Environment(AppModel.self) private var model
    @State private var answer = Resource()
    @State private var picked: Double?

    var body: some View {
        let json = answer.json
        let bins = json["bins"].array
        let chosen = picked.flatMap { at in bins.first { ($0["i"].double ?? -1) == at.rounded(.down) } }
        DetailPage(title: "Įtampa", resource: answer) {
            if !json.isNull {
                DarkTile(title: chosen.flatMap { $0["h"].string ?? $0["h"].double.map { String(format: "%02d:%02d", Int($0), Int($0 * 60) % 60) } } ?? json["latest"]["time"].string ?? "Dabar") {
                    let level = chosen?["level"].double ?? json["latest"]["level"].double
                    BigNumber(level.map { String(Int($0.rounded())) } ?? "–", unit: "", tint: Dark.stress(level ?? 0), size: 56)
                    Text(chosen.flatMap { $0["hrAvg"].double.map { "pulsas \(Fmt.whole($0))" } } ?? json["latest"]["label"].string ?? "").foregroundStyle(.secondary)
                    Chart {
                        ForEach(Array(bins.enumerated()), id: \.offset) { _, bin in
                            if let i = bin["i"].double, let value = bin["level"].double {
                                BarMark(xStart: .value("Nuo", i + 0.08), xEnd: .value("Iki", i + 0.92), y: .value("Įtampa", value))
                                    .foregroundStyle(bin["sleep"].bool ? Color.blue : Dark.stress(value))
                            }
                        }
                    }
                    .chartXScale(domain: 0...Double(max(bins.count, 1)))
                    .chartYScale(domain: 0...100)
                    .chartXAxis { AxisMarks(values: [0, 12, 24, 36]) { value in AxisValueLabel { Text("\((value.as(Double.self) ?? 0) / 2, specifier: "%.0f") h") } } }
                    .chartXSelection(value: $picked)
                    .frame(height: 200)
                    HStack(spacing: 12) {
                        ForEach([("Ramu", Color.blue), ("Vidutinė", Dark.green), ("Pakilusi", Color.orange), ("Aukšta", Color.red)], id: \.0) { item in
                            Label(item.0, systemImage: "circle.fill").font(.caption2).foregroundStyle(item.1)
                        }
                    }
                }
                let parts = json["dist"].array
                if !parts.isEmpty {
                    DarkTile(title: "Dienos pasiskirstymas") {
                        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                            Line(name: part["label"].string ?? "", value: [part["hours"].double.map(Fmt.hours), part["pct"].double.map { "\(Fmt.whole($0)) %" }].compactMap { $0 }.joined(separator: " · "))
                        }
                    }
                }
                let week = points(json["days7"], value: "avg")
                if week.count > 1 {
                    DarkTile(title: "7 dienų vidurkis") {
                        Chart(week) { BarMark(x: .value("Diena", $0.date, unit: .day), y: .value("Įtampa", $0.value)).foregroundStyle(Dark.stress($0.value)) }
                            .chartYScale(domain: 0...100)
                            .frame(height: 120)
                    }
                }
            }
        }
        .task { await answer.load("/api/d/stress", model: model) }
    }
}

/// The markers of health with half a year of each; `only` leaves one of them.
struct HealthMetricsDetail: View {
    @Environment(AppModel.self) private var model
    var only: String?
    @State private var answer = Resource()

    var body: some View {
        let metrics = answer.json["metrics"].array.filter { only == nil || $0["id"].string == only }
        DetailPage(title: only == nil ? "Sveikata" : metrics.first?["label"].string ?? "Sveikata", resource: answer) {
            ScalePicker()
            ForEach(Array(metrics.enumerated()), id: \.offset) { _, metric in
                MetricCard(metric: metric)
            }
        }
        .task { await answer.load("/api/d/health", model: model) }
    }
}

/// The steps of two weeks, as the first page has them.
struct StepsDetail: View {
    let steps: JSON
    @State private var picked: Date?

    var body: some View {
        let days = points(steps["days"])
        let usual = steps["stepsAvg30"].double
        let chosen = picked.flatMap { date in days.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
        let value = chosen?.value ?? steps["todaySteps"].double
        DetailPage(title: "Žingsniai") {
            DarkTile(title: chosen.map { Day.string($0.date) } ?? "Šiandien") {
                BigNumber(value.map(Fmt.whole) ?? "–", unit: "", tint: Dark.green, size: 56)
                if let usual { Text("įprastai \(Fmt.whole(usual))").foregroundStyle(.secondary) }
                if days.count > 1 {
                    Chart {
                        ForEach(days) { day in
                            BarMark(x: .value("Diena", day.date, unit: .day), y: .value("Žingsniai", day.value))
                                .foregroundStyle(Dark.green.opacity(chosen == nil || chosen?.id == day.id ? 1 : 0.35))
                        }
                        if let usual {
                            RuleMark(y: .value("Įprastai", usual)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                    }
                    .chartXSelection(value: $picked)
                    .frame(height: 180)
                    .sensoryFeedback(.selection, trigger: chosen?.id)
                }
            }
            DarkTile(title: "Palyginimas") {
                Line(name: "Vakar", value: steps["yesterdaySteps"].double.map(Fmt.whole) ?? "–")
                Line(name: "30 dienų vidurkis", value: usual.map(Fmt.whole) ?? "–")
            }
        }
    }
}

/// The workouts of the half year the server sends, with the week and the month in numbers.
struct WorkoutsDetail: View {
    let json: JSON

    var body: some View {
        let week = json["week"]
        let list = json["workouts"].array
        DetailPage(title: "Treniruotės") {
            DarkTile(title: "Ši savaitė") {
                Line(name: "Kardio minutės", value: Self.share(week["cardioMin"].int, week["cardioGoal"].int))
                Line(name: "Jėgos dienos", value: Self.share(week["strengthDays"].int, week["strengthGoal"].int))
            }
            DarkTile(title: "Šis mėnuo") {
                Line(name: "Treniruotės", value: json["thisMonthN"].int.map(String.init) ?? "–")
                Line(name: "Praėjusį mėnesį iki šios dienos", value: json["lastMonthToDateN"].int.map(String.init) ?? "–")
                Line(name: "Aktyvios dienos", value: json["activeDays"].int.map(String.init) ?? "–")
                Line(name: "Savaitės iš eilės", value: json["weekStreak"].int.map(String.init) ?? "–")
            }
            DarkTile(title: "Pusmetis: \(list.count)") {
                LazyVStack(spacing: 10) {
                    ForEach(Array(list.enumerated()), id: \.offset) { index, workout in
                        if index > 0 { Divider() }
                        WorkoutRow(workout: workout)
                    }
                }
            }
        }
    }

    private static func share(_ value: Int?, _ goal: Int?) -> String {
        guard let value else { return "–" }
        return goal.map { "\(value) iš \($0)" } ?? "\(value)"
    }
}

/// The estimate of the battery with the words about how it is made.
struct EstimateDetail: View {
    let home: JSON

    var body: some View {
        let hours = home["stressHourly"]["hours"].array
        DetailPage(title: "Baterija") {
            EstimateTile(home: home)
            DarkTile(title: "Iš ko susideda") {
                Line(name: "Ryto atsigavimas", value: home["recovery"]["today"]["score"].int.map { "\($0) %" } ?? "–")
                Line(name: "Miego valandos", value: "\(hours.filter { $0["sleep"].bool }.count)")
                Line(name: "Treniruočių valandos", value: "\(hours.filter { $0["workout"].bool }.count)")
                Text("Tai programos įvertis, o ne matavimas: jis rodomas, kol serveris neturi savo baterijos skaičių.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The weight of a month, as the first page has it.
struct WeightDetail: View {
    let weight: JSON
    @State private var picked: Date?

    var body: some View {
        let days = points(weight["trend"])
        let chosen = picked.flatMap { date in days.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
        let value = chosen?.value ?? weight["latest"]["v"].double
        DetailPage(title: "Svoris") {
            DarkTile(title: chosen.map { Day.string($0.date) } ?? "Paskutinis") {
                BigNumber(value.map { Fmt.number($0, digits: 1) } ?? "–", unit: "kg", tint: .primary, size: 56)
                if days.count > 1 {
                    Chart {
                        ForEach(days) { day in
                            LineMark(x: .value("Diena", day.date), y: .value("kg", day.value)).foregroundStyle(Dark.violet)
                            PointMark(x: .value("Diena", day.date), y: .value("kg", day.value)).foregroundStyle(Dark.violet).symbolSize(chosen?.id == day.id ? 120 : 24)
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXSelection(value: $picked)
                    .frame(height: 180)
                    .sensoryFeedback(.selection, trigger: chosen?.id)
                }
            }
            if let first = days.first, let last = days.last, days.count > 1 {
                let change = last.value - first.value
                DarkTile(title: "30 dienų") {
                    Line(name: "Pokytis", value: (change > 0 ? "+" : "") + Fmt.number(change, digits: 1) + " kg")
                    Line(name: "Mažiausias", value: Fmt.number(days.map(\.value).min() ?? 0, digits: 1) + " kg")
                    Line(name: "Didžiausias", value: Fmt.number(days.map(\.value).max() ?? 0, digits: 1) + " kg")
                }
            }
        }
    }
}

/// A warning that has no marker of its own: its words, and the list it was made from.
struct AlertDetail: View {
    let alert: JSON
    let home: JSON

    var body: some View {
        DetailPage(title: "Įspėjimas") {
            DarkTile(title: alert["title_lt"].string ?? "Dėmesio") {
                if let detail = alert["detail_lt"].string { Text(detail).font(.subheadline) }
                if let since = alert["since"].string { Line(name: "Nuo", value: since) }
            }
            if alert["rule"].string == "import_stale" {
                DarkTile(title: "Duomenų šaltiniai") {
                    ForEach(Array(home["importHealth"].array.enumerated()), id: \.offset) { _, source in
                        Line(name: source["source"].string ?? "–", value: source["ageH"].double.map { "prieš \(Fmt.whole($0)) val." } ?? "–",
                             tint: source["stale"].bool ? .orange : .primary)
                    }
                }
            }
            if alert["rule"].string == "meds_missed" {
                DarkTile(title: "Vaistai šiandien ir vakar") {
                    ForEach(Array((home["medications"]["today"].array + home["medications"]["yesterday"].array).enumerated()), id: \.offset) { _, dose in
                        Line(name: dose["medication"].string ?? "–",
                             value: [dose["d"].string, dose["status"].string == "Taken" ? "išgerta" : "neišgerta"].compactMap { $0 }.joined(separator: " · "))
                    }
                }
            }
        }
    }
}
