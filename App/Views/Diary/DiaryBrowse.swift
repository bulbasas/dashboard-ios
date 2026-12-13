import DashKit
import SwiftUI

/// A month with a dot on the days that have entries.
struct MonthSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var day: String
    @State private var month = ""
    @State private var answer = Resource()

    private static let moods: [Color] = [.red, .orange, .yellow, .mint, .green]

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }

    /// The cells of the grid: nil before the first day, then the days as the server names them.
    private var cells: [String?] {
        guard let first = Day.date(month + "-01"), let range = calendar.range(of: .day, in: .month, for: first) else { return [] }
        let lead = (calendar.component(.weekday, from: first) + 5) % 7
        return Array(repeating: nil, count: lead) + range.map { String(format: "%@-%02d", month, $0) }
    }

    var body: some View {
        let days = answer.json["days"]
        let today = Day.today()
        NavigationStack {
            VStack(spacing: 14) {
                HStack {
                    Button("Ankstesnis", systemImage: "chevron.left") { shift(-1) }.labelStyle(.iconOnly)
                    Spacer()
                    Text(Day.date(month + "-01")?.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "lt_LT"))) ?? month)
                        .font(.headline)
                    Spacer()
                    Button("Kitas", systemImage: "chevron.right") { shift(1) }.labelStyle(.iconOnly).disabled(month >= String(today.prefix(7)))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                    ForEach(["P", "A", "T", "K", "Pn", "Š", "S"], id: \.self) { Text($0).font(.caption2).foregroundStyle(.secondary) }
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        if let cell {
                            let info = days[cell]
                            let count = info["n"].int ?? 0
                            Button {
                                day = cell
                                dismiss()
                            } label: {
                                VStack(spacing: 2) {
                                    Text(String(Int(cell.suffix(2)) ?? 0)).font(.callout).monospacedDigit()
                                    Circle()
                                        .fill(count > 0 ? (info["mood"].int.map { Self.moods[min(max($0, 1), 5) - 1] } ?? Theme.accent) : Color.clear)
                                        .frame(width: 6, height: 6)
                                }
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(cell == day ? AnyShapeStyle(Theme.accent.opacity(0.18)) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: 10))
                                .overlay {
                                    if cell == today { RoundedRectangle(cornerRadius: 10).stroke(Theme.accent, lineWidth: 1) }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(cell > today)
                            .opacity(cell > today ? 0.3 : 1)
                        } else {
                            Color.clear.frame(height: 42)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("Diena")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Uždaryti") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Šiandien") { day = today; dismiss() } }
            }
            .task(id: month) {
                if month.isEmpty { month = String(day.prefix(7)) }
                await answer.load("/api/diary/month", ["m": month.isEmpty ? String(day.prefix(7)) : month], model: model)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func shift(_ months: Int) {
        guard let first = Day.date(month + "-01"), let next = calendar.date(byAdding: .month, value: months, to: first) else { return }
        month = String(Day.string(next).prefix(7))
    }
}

/// All the entries, newest first, with a search; or the bin, with the way back.
struct TimelineScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var day: String
    var trash = false
    @State private var query = ""
    @State private var photosOnly = false
    @State private var entries: [JSON] = []
    @State private var next: Int? = 0
    @State private var total: Int?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem { Label(problem, systemImage: "wifi.slash").font(.footnote).foregroundStyle(.orange) }
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                Button {
                    if !trash, let date = entry["local_date"].string {
                        day = String(date.prefix(10))
                        dismiss()
                    }
                } label: {
                    row(entry)
                }
                .buttonStyle(.plain)
                .swipeActions {
                    if trash {
                        Button("Atkurti", systemImage: "arrow.uturn.backward") { Task { await restore(entry) } }.tint(.green)
                    }
                }
                .onAppear {
                    if index == entries.count - 1 { Task { await more() } }
                }
            }
        }
        .overlay {
            if entries.isEmpty && next == nil {
                ContentUnavailableView(trash ? "Šiukšlinė tuščia" : "Nieko nerasta", systemImage: trash ? "trash" : "magnifyingglass")
            }
        }
        .page()
        .navigationTitle(trash ? "Šiukšlinė" : total.map { "Įrašai: \($0)" } ?? "Įrašai")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Ieškoti įrašuose")
        .toolbar {
            if !trash {
                ToolbarItem(placement: .topBarTrailing) {
                    Toggle(isOn: $photosOnly) { Label("Tik su nuotraukomis", systemImage: "photo") }.toggleStyle(.button)
                }
            }
        }
        .task(id: query + (photosOnly ? "1" : "0")) {
            // Wait for the typing to stop.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            entries = []
            next = 0
            await more()
        }
    }

    private func row(_ entry: JSON) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(String((entry["local_date"].string ?? "").prefix(10))).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).monospacedDigit()
                if let time = entry["local_time"].string { Text(time).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
                Spacer()
                if let rating = entry["rating"].int, rating > 0 { Text(String(repeating: "★", count: rating)).font(.caption).foregroundStyle(Theme.amber) }
                if !entry["media"].array.isEmpty { Label("\(entry["media"].array.count)", systemImage: "photo").font(.caption).foregroundStyle(.secondary) }
            }
            if let title = entry["title"].string { Text(title).font(.headline) }
            if let body = entry["body"].string { Text(body).font(.subheadline).lineLimit(3) }
            let labels = entry["tags"].array.compactMap { $0.string }.map { "#\($0)" } + entry["people"].array.compactMap { $0.string }.map { "@\($0)" }
            if !labels.isEmpty { Text(labels.joined(separator: "  ")).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func more() async {
        guard let api = model.api, let offset = next else { return }
        var ask = ["limit": "30", "offset": "\(offset)"]
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { ask["q"] = query }
        if photosOnly { ask["has_photo"] = "1" }
        if trash { ask["deleted"] = "1" }
        do {
            let answer = try JSON(data: try await api.get("/api/diary/entries", ask))
            guard next == offset else { return }
            entries += answer["entries"].array
            next = answer["next"].int
            total = answer["total"].int
            problem = nil
        } catch is CancellationError {
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko gauti įrašų"
            next = nil
        }
    }

    private func restore(_ entry: JSON) async {
        guard let api = model.api, let id = entry["id"].int else { return }
        do {
            try await api.call("POST", "/api/diary/entries/\(id)/restore")
            entries.removeAll { $0["id"].int == id }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko atkurti"
        }
    }
}

/// Every picture of the entries, newest first.
struct GalleryScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var day: String
    @State private var media: [JSON] = []
    @State private var next: Int? = 0
    @State private var viewer: ViewerSeed?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 2)], spacing: 2) {
                ForEach(Array(media.enumerated()), id: \.offset) { index, item in
                    MediaTile(item: .saved(item["id"].string ?? ""))
                        .aspectRatio(1, contentMode: .fill)
                        .clipped()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let date = item["date"].string {
                                day = String(date.prefix(10))
                                dismiss()
                            }
                        }
                        .contextMenu {
                            Button("Rodyti per visą ekraną", systemImage: "arrow.up.left.and.arrow.down.right") {
                                viewer = ViewerSeed(items: media.compactMap { $0["id"].string }.map { MediaRef.saved($0) }, start: index)
                            }
                        }
                        .onAppear {
                            if index == media.count - 1 { Task { await more() } }
                        }
                }
            }
        }
        .overlay {
            if media.isEmpty && next == nil { ContentUnavailableView("Nuotraukų dar nėra", systemImage: "photo.on.rectangle.angled") }
        }
        .page()
        .navigationTitle("Galerija")
        .navigationBarTitleDisplayMode(.inline)
        .task { if media.isEmpty { await more() } }
        .fullScreenCover(item: $viewer) { MediaViewer(seed: $0) }
    }

    private func more() async {
        guard let api = model.api, let offset = next else { return }
        guard let data = try? await api.get("/api/diary/gallery", ["limit": "90", "offset": "\(offset)"]), let answer = try? JSON(data: data), next == offset else {
            next = nil
            return
        }
        media += answer["media"].array
        next = answer["next"].int
    }
}

/// The diary in numbers.
struct DiaryStatsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var answer = Resource()

    private static let weekdays = ["Pr", "An", "Tr", "Kt", "Pn", "Št", "Sk"]

    var body: some View {
        let json = answer.json
        ScrollView {
            VStack(spacing: 12) {
                Freshness(resource: answer)
                if !json.isNull {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        Tile(title: "Įrašai", value: Fmt.whole(json["entries"].double ?? 0), symbol: "book.closed.fill")
                        Tile(title: "Dienos", value: Fmt.whole(json["days"].double ?? 0), symbol: "calendar", tint: .blue)
                        Tile(title: "Žodžiai", value: Fmt.whole(json["words"].double ?? 0), symbol: "text.alignleft", tint: .indigo)
                        Tile(title: "Nuotraukos", value: Fmt.whole(json["photos"].double ?? 0), symbol: "photo.fill", tint: .teal)
                        Tile(title: "Serija", value: "\(json["streak_days"].int ?? 0)", unit: "d.", note: "ilgiausia \(json["best_streak"].int ?? 0) d.", symbol: "flame.fill", tint: .orange)
                        Tile(title: "Vid. įvertinimas", value: json["avg_rating"].double.map { Fmt.number($0, digits: 1) } ?? "–", symbol: "star.fill", tint: Theme.amber)
                    }
                    bars("Savaitės dienos", json["weekdays"].array.map { (Self.weekdays[min(max($0["d"].int ?? 0, 0), 6)], $0["n"].int ?? 0) })
                    bars("Mėnesiai", json["months"].array.prefix(12).reversed().map { (String(($0["month"].string ?? "").suffix(2)), $0["entries"].int ?? 0) })
                    labels("Žymos", json["tags"].array, "#")
                    labels("Žmonės", json["people"].array, "@")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .page()
        .navigationTitle("Statistika")
        .navigationBarTitleDisplayMode(.inline)
        .task { await answer.load("/api/diary/stats", model: model) }
    }

    @ViewBuilder private func bars(_ title: String, _ values: [(String, Int)]) -> some View {
        let top = max(values.map(\.1).max() ?? 0, 1)
        if !values.isEmpty {
            Card(title: title, symbol: "chart.bar.fill", tint: Theme.accent) {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        VStack(spacing: 4) {
                            Text("\(value.1)").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                            RoundedRectangle(cornerRadius: 4).fill(Theme.gradient).frame(height: max(4, 90 * CGFloat(value.1) / CGFloat(top)))
                            Text(value.0).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder private func labels(_ title: String, _ list: [JSON], _ mark: String) -> some View {
        if !list.isEmpty {
            Card(title: title, symbol: "tag.fill", tint: Theme.accent) {
                Text(list.prefix(40).map { "\(mark)\($0["name"].string ?? "") \($0["n"].int ?? 0)" }.joined(separator: "   "))
                    .font(.subheadline)
            }
        }
    }
}

/// The days as a gallery: every day the phone took pictures is a tile of its photos; a tap opens that day.
struct DaysGalleryScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var day: String
    @State private var months: [(month: String, days: [JSON])] = []
    /// The month to ask for next; nil when the library has ended.
    @State private var next: String? = String(Day.today().prefix(7))
    @State private var problem: String?
    @State private var loading = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                ForEach(months, id: \.month) { group in
                    Section {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                            ForEach(Array(group.days.enumerated()), id: \.offset) { _, item in
                                Button {
                                    if let date = item["date"].string {
                                        day = date
                                        dismiss()
                                    }
                                } label: {
                                    DayTile(item: item)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        Text(Day.date(group.month + "-01")?.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "lt_LT"))).capitalized ?? group.month)
                            .font(.headline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .glassEffect(.regular, in: .capsule)
                            .padding(.vertical, 4)
                    }
                }
                if next != nil {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .onAppear { Task { await more() } }
                }
                if let problem {
                    Label(problem, systemImage: "wifi.slash").font(.footnote).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 24)
        }
        .overlay {
            if months.isEmpty && next == nil && problem == nil {
                ContentUnavailableView("Nuotraukų nerasta", systemImage: "photo.stack")
            }
        }
        .page()
        .navigationTitle("Dienos")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Asks month after month back in time until one has photos; an empty stretch of a year ends the search.
    private func more() async {
        guard let api = model.api, !loading else { return }
        loading = true
        defer { loading = false }
        var empty = 0
        while let month = next, empty < 12 {
            do {
                let answer = try JSON(data: try await api.get("/api/diary/photo-days", ["m": month]))
                let days = answer["days"].array
                let before = Self.previous(month)
                next = (answer["first"].string.map { before >= $0 } ?? false) ? before : nil
                if !days.isEmpty {
                    months.append((month, days))
                    return
                }
                empty += 1
            } catch is CancellationError {
                return
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko gauti nuotraukų"
                next = nil
                return
            }
        }
        next = nil
    }

    private static func previous(_ month: String) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return month }
        return parts[1] == 1 ? String(format: "%04d-12", parts[0] - 1) : String(format: "%04d-%02d", parts[0], parts[1] - 1)
    }
}

/// A day as a small collage: one large photo and two beside it, the date and the count on top.
private struct DayTile: View {
    let item: JSON

    var body: some View {
        let photos = item["photos"].array.compactMap { $0.string }
        let date = item["date"].string.flatMap { Day.date($0) }
        GeometryReader { box in
            HStack(spacing: 2) {
                if let first = photos.first {
                    RemoteImage(path: "/api/diary/phone/\(first)", query: ["s": "t"])
                }
                if photos.count >= 3 {
                    VStack(spacing: 2) {
                        RemoteImage(path: "/api/diary/phone/\(photos[1])", query: ["s": "t"])
                        RemoteImage(path: "/api/diary/phone/\(photos[2])", query: ["s": "t"])
                    }
                    .frame(width: box.size.width / 3)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 0) {
                Text(date?.formatted(.dateTime.day().weekday(.wide).locale(Locale(identifier: "lt_LT"))) ?? "")
                    .font(.subheadline.weight(.semibold))
                Text("\(item["n"].int ?? 0) nuotr.").font(.caption2).opacity(0.85)
            }
            .foregroundStyle(.white)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityLabel(item["date"].string ?? "")
    }
}
