import DashKit
import SwiftUI

struct DiaryScreen: View {
    @Environment(AppModel.self) private var model
    @State private var day = Day.today()
    @State private var answer = Resource()
    @State private var writing = false
    @State private var choosing = false

    private var json: JSON { answer.json }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Freshness(resource: answer)
                    if !json.isNull {
                        summary
                        entries
                        feed
                        past
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .page()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Pasirinkti dieną", systemImage: "calendar") { choosing = true }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Ankstesnė diena", systemImage: "chevron.left") { move(-1) }
                    Button("Kita diena", systemImage: "chevron.right") { move(1) }
                        .disabled(day >= Day.today())
                    Button("Naujas įrašas", systemImage: "square.and.pencil") { writing = true }
                }
            }
            .refreshable { await load() }
            .task(id: day) { await load() }
            .sheet(isPresented: $writing) {
                NewEntrySheet(day: day) { await load() }
            }
            .sheet(isPresented: $choosing) {
                DayPicker(day: $day)
            }
        }
    }

    private var title: String {
        guard let date = Day.date(day) else { return day }
        if day == Day.today() { return "Šiandien" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.wide).year().locale(Locale(identifier: "lt_LT")))
    }

    private func move(_ days: Int) {
        if let next = Day.shifted(day, by: days), next <= Day.today() { day = next }
    }

    private func load() async {
        await answer.load("/api/diary/day", ["date": day], model: model)
    }

    @ViewBuilder private var summary: some View {
        let stats = json["stats"]
        Card {
            HStack(spacing: 0) {
                stat(stats["sleep"].string, "miegas", "moon.fill", .indigo)
                stat(stats["recovery"].int.map(String.init), "atsigavimas", "bolt.heart.fill", Theme.band(stats["recovery"].int))
                stat(stats["steps"].double.map(Fmt.whole), "žingsniai", "figure.walk", .green)
            }
            if let weather = json["weather"]["line"].string ?? json["weather"]["text"].string {
                Label(weather, systemImage: "cloud.sun").font(.subheadline)
            }
            if let rise = json["sun"]["rise"].string, let set = json["sun"]["set"].string {
                Label("Saulė \(rise)–\(set)" + (json["sun"]["length"].string.map { " · \($0)" } ?? ""), systemImage: "sunrise")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(json["place"]["stops"].array.compactMap { $0["name"].string }.uniqued().prefix(4).enumerated()), id: \.offset) { _, name in
                Label(name, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func stat(_ value: String?, _ name: String, _ symbol: String, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(value ?? "–").font(.headline).monospacedDigit()
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var entries: some View {
        let list = json["entries"].array
        if list.isEmpty {
            Card {
                Text("Šiai dienai įrašų nėra").foregroundStyle(.secondary)
            }
        }
        ForEach(Array(list.enumerated()), id: \.offset) { _, entry in
            Card {
                HStack(alignment: .firstTextBaseline) {
                    if let title = entry["title"].string { Text(title).font(.headline) }
                    Spacer()
                    if let time = entry["local_time"].string { Text(time).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                }
                if let body = entry["body"].string {
                    Text(body).textSelection(.enabled)
                }
                let media = entry["media"].array.compactMap { $0["id"].string }
                if !media.isEmpty {
                    strip(media.map { ("/api/diary/media/\($0)", "m") })
                }
                let labels = entry["tags"].array.compactMap { $0.string }.map { "#\($0)" } + entry["people"].array.compactMap { $0.string }
                if !labels.isEmpty {
                    Text(labels.joined(separator: "  ")).font(.footnote).foregroundStyle(Theme.accent)
                }
                if let place = entry["place"].string {
                    Label(place, systemImage: "mappin").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var feed: some View {
        let items = json["feed"].array
        if !items.isEmpty {
            Card(title: "Dienos įvykiai", symbol: "list.bullet.below.rectangle") {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Divider() }
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: Theme.symbol(item["icon"].string))
                            .foregroundStyle(Theme.tone(item["tone"].string))
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item["title"].string ?? "")
                            if let meta = item["meta"].string {
                                Text(meta).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if let time = item["time"].string {
                            Text(time).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    let photos = item["photos"].array.compactMap { $0.string }
                    if !photos.isEmpty {
                        strip(photos.prefix(40).map { ("/api/diary/phone/\($0)", "t") })
                    }
                }
            }
        }
    }

    @ViewBuilder private var past: some View {
        let items = json["past"].array
        if !items.isEmpty {
            Card(title: "Šią dieną anksčiau", symbol: "clock.arrow.circlepath") {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Divider() }
                    Button {
                        if let date = item["date"].string { day = String(date.prefix(10)) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item["date"].string.map { String($0.prefix(4)) } ?? "").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                            if let title = item["title"].string { Text(title).font(.subheadline.weight(.semibold)) }
                            if let text = item["text"].string { Text(text).font(.subheadline).lineLimit(4) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// A row of pictures: (path, size).
    private func strip(_ pictures: [(String, String)]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(Array(pictures.enumerated()), id: \.offset) { _, picture in
                    RemoteImage(path: picture.0, query: ["s": picture.1])
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .frame(height: 96)
    }
}

private extension Array where Element: Hashable {
    /// Without repeats, in the first order.
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

private struct DayPicker: View {
    @Binding var day: String
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            DatePicker("Diena", selection: $date, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .environment(\.locale, Locale(identifier: "lt_LT"))
                .padding()
                .navigationTitle("Diena")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Šiandien") { day = Day.today(); dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Rodyti") { day = Day.string(date); dismiss() } }
                }
        }
        .presentationDetents([.medium, .large])
        .onAppear { date = Day.date(day) ?? Date() }
    }
}

struct NewEntrySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let day: String
    let saved: () async -> Void
    @State private var text = ""
    @State private var busy = false
    @State private var problem: String?
    /// The same for every try, so a repeat after a lost answer makes no second entry.
    @State private var clientID = UUID().uuidString.lowercased()
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $text)
                    .focused($typing)
                    .scrollContentBackground(.hidden)
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 16)
            .navigationTitle(day == Day.today() ? "Naujas įrašas" : day)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Atšaukti") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Išsaugoti") { Task { await save() } }
                        .disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { typing = true }
            .interactiveDismissDisabled(!text.isEmpty)
        }
    }

    private func save() async {
        guard let api = model.api, !busy else { return }
        busy = true
        defer { busy = false }
        var entry: [String: Any] = ["date": day, "body": text.trimmingCharacters(in: .whitespacesAndNewlines), "client_id": clientID]
        if day == Day.today() {
            let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
            entry["time"] = String(format: "%02d:%02d", now.hour ?? 0, now.minute ?? 0)
        }
        do {
            try await api.send("POST", "/api/diary/entries", body: entry)
            await saved()
            dismiss()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
        }
    }
}
