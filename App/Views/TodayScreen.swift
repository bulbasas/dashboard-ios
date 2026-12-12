import Charts
import DashKit
import SwiftUI

struct TodayScreen: View {
    @Environment(AppModel.self) private var model
    @State private var home = Resource()
    @State private var settings = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Freshness(resource: home)
                    if !home.json.isNull {
                        alerts
                        recovery
                        LazyVGrid(columns: columns, spacing: 12) { tiles }
                        tasks
                        time
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .page()
            .navigationTitle("Šiandien")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Nustatymai", systemImage: "gearshape") { settings = true }
                }
            }
            .refreshable { await home.load("/api/home", model: model) }
            .task { await home.load("/api/home", model: model) }
            .sheet(isPresented: $settings) { SettingsScreen() }
        }
    }

    @ViewBuilder private var alerts: some View {
        ForEach(Array(home.json["alerts"].array.enumerated()), id: \.offset) { _, alert in
            Card(title: alert["title_lt"].string ?? "Dėmesio", symbol: "exclamationmark.triangle.fill", tint: alert["level"].string == "crit" ? .red : .orange) {
                if let detail = alert["detail_lt"].string { Text(detail).font(.subheadline) }
            }
        }
    }

    @ViewBuilder private var recovery: some View {
        let day = home.json["recovery"]["today"]
        let score = day["score"].int
        Card(title: "Atsigavimas", symbol: "bolt.heart.fill", tint: Theme.band(score)) {
            HStack(spacing: 18) {
                ScoreRing(score: score)
                VStack(alignment: .leading, spacing: 6) {
                    Text(score.map { RecoveryBand(score: $0).name } ?? "Nėra duomenų").font(.title3.weight(.semibold))
                    if let hrv = day["hrv"].double {
                        Text("HRV \(Fmt.whole(hrv)) ms" + (day["hrvBase"].double.map { " · įprastai \(Fmt.whole($0))" } ?? ""))
                    }
                    if let rhr = day["rhr"].double {
                        Text("Pulsas \(Fmt.whole(rhr))" + (day["rhrBase"].double.map { " · įprastai \(Fmt.whole($0))" } ?? ""))
                    }
                    if let sentence = home.json["health"]["sentence"].string {
                        Text(sentence).foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
            }
            let trend = points(home.json["recovery"]["trend"])
            if trend.count > 2 {
                Chart(trend) { point in
                    BarMark(x: .value("Diena", point.date, unit: .day), y: .value("Balas", point.value))
                        .foregroundStyle(Theme.band(Int(point.value)).opacity(0.8))
                }
                .chartYScale(domain: 0...100)
                .chartYAxis(.hidden)
                .frame(height: 64)
                .accessibilityLabel("Atsigavimas per 30 dienų")
            }
        }
    }

    @ViewBuilder private var tiles: some View {
        let sleep = home.json["sleep"]
        if let total = sleep["last"]["total"].double {
            Tile(title: "Miegas", value: Fmt.hours(total),
                 note: sleep["avg30"].double.map { "30 d. vidurkis \(Fmt.hours($0))" } ?? "",
                 symbol: "moon.fill", tint: .indigo)
        }
        let steps = home.json["stepsEnergy"]
        if let today = steps["todaySteps"].double {
            Tile(title: "Žingsniai", value: Fmt.whole(today),
                 note: steps["stepsAvg30"].double.map { "vidurkis \(Fmt.whole($0))" } ?? "",
                 symbol: "figure.walk", tint: .green)
        }
        if let kcal = steps["todayKcal"].double {
            Tile(title: "Aktyvi energija", value: Fmt.whole(kcal), unit: "kcal",
                 note: steps["yesterdayKcal"].double.map { "vakar \(Fmt.whole($0))" } ?? "",
                 symbol: "flame.fill", tint: .orange)
        }
        let exertion = home.json["exertion"]
        if let score = exertion["score"].double {
            Tile(title: "Krūvis", value: Fmt.number(score, digits: 0), unit: "/ 10",
                 note: exertion["label"].string ?? "", symbol: "figure.run", tint: .pink)
        }
        if let weight = home.json["weight"]["latest"]["v"].double {
            Tile(title: "Svoris", value: Fmt.number(weight, digits: 1), unit: "kg", symbol: "scalemass.fill", tint: .teal)
        }
        if let taken = home.json["medications"]["overallPct"].int {
            Tile(title: "Vaistai", value: "\(taken)", unit: "%", note: "išgerta laiku", symbol: "pills.fill", tint: .blue)
        }
    }

    @ViewBuilder private var tasks: some View {
        let block = home.json["tasks"]
        if !block.isNull {
            let counts = block["counts"]
            Card(title: "Užduotys", symbol: "checklist", tint: Theme.accent) {
                HStack(spacing: 18) {
                    count(counts["today"].int, "šiandien")
                    count(counts["overdue"].int, "vėluoja", tint: (counts["overdue"].int ?? 0) > 0 ? .red : .primary)
                    count(counts["inbox"].int, "gautieji")
                    count(counts["doneToday"].int, "atlikta", tint: .green)
                }
                let lines = (block["focus"].array + block["doing"].array + block["overdue"].array + block["dueToday"].array)
                    .compactMap { $0["title"].string }
                ForEach(Array(lines.prefix(6).enumerated()), id: \.offset) { _, title in
                    Label(title, systemImage: "circle").font(.subheadline).lineLimit(2)
                }
            }
        }
    }

    @ViewBuilder private var time: some View {
        let toggl = home.json["toggl"]
        if toggl["connected"].bool, let week = toggl["hoursThisWeek"].double {
            Card(title: "Laikas šią savaitę", symbol: "timer", tint: .pink) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Fmt.hours(week)).font(.title2.weight(.semibold)).monospacedDigit()
                    Spacer()
                    if let last = toggl["hoursLastWeek"].double {
                        Text("praėjusią \(Fmt.hours(last))").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(toggl["top5"].array.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(row["project"].string ?? "Be projekto")
                        Spacer()
                        Text(Fmt.hours(row["hoursThisWeek"].double ?? 0)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func count(_ value: Int?, _ name: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.map(String.init) ?? "–").font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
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

    var body: some View {
        NavigationStack {
            Form {
                Section("Serveris") {
                    LabeledContent("Adresas", value: model.api?.base.host() ?? "–")
                }
                Section {
                    Button("Atsijungti", role: .destructive) { asking = true }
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
            }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}
