import DashKit
import MapKit
import SwiftUI

/// A day of the diary: what was written, what gathered by itself, the pictures, the places.
struct DiaryScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scene
    @State private var shown = ShownDay(today: Day.today())
    @State private var answer = Resource()
    @State private var editor: EditorSeed?
    @State private var viewer: ViewerSeed?
    @State private var choosing = false
    @State private var chosen: Set<String> = []
    @State private var picked: Set<String> = []
    @State private var allPhotos = false
    @State private var problem: String?
    @State private var page: Page?
    /// The editor that just closed has saved its entry.
    @State private var stored = false
    @State private var drafts: [DiaryDraft] = []
    @State private var removed: Removed?

    /// An entry that has just gone to the bin.
    private struct Removed: Equatable {
        let id: Int
        let stamp = Date()
    }

    private enum Page: Hashable {
        case calendar, days, timeline, gallery, stats, trash
    }

    private var json: JSON { answer.json }
    private var day: String { shown.day }
    /// The day for the pages that choose one.
    private var choice: Binding<String> { Binding(get: { shown.day }, set: { show($0) }) }

    var body: some View {
        NavigationStack {
            screen
                .onAppear {
                    drafts = Drafts.diary
                    follow(back: true)
                }
                .onDisappear { shown.leave() }
                .onChange(of: scene) { _, now in
                    if now == .active { follow(back: true) }
                    if now == .background { shown.leave() }
                }
                // Midnight, or another time zone.
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in follow() }
                .sheet(item: $editor, onDismiss: closed) { seed in
                    EntryEditor(seed: seed, saved: {
                        stored = true
                        await load()
                    }, deleted: { removed = Removed(id: $0) })
                }
                .fullScreenCover(item: $viewer) { MediaViewer(seed: $0) }
                .alert("Nepavyko", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                    Button("Gerai", role: .cancel) {}
                } message: {
                    Text(problem ?? "")
                }
        }
        .safeAreaInset(edge: .bottom) { wayBack }
        .animation(.snappy, value: removed)
    }

    @ViewBuilder private var wayBack: some View {
        if let entry = removed {
            NoticeBar(text: "Ištrinta", symbol: "trash.fill", tint: .secondary, action: "Atkurti") {
                Task { await restore(entry.id) }
            }
            .task(id: entry) {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { removed = nil }
            }
        }
    }

    private var screen: some View {
        ScrollView {
            VStack(spacing: 12) {
                week
                Freshness(resource: answer)
                unfinished
                if !json.isNull {
                    summary
                    mood
                    entries
                    board
                    map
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
                Button("Kalendorius", systemImage: "calendar") { page = .calendar }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("Dienos kaip galerija", systemImage: "photo.stack") { page = .days }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu("Daugiau", systemImage: "ellipsis.circle") {
                    Button("Visi įrašai ir paieška", systemImage: "magnifyingglass") { page = .timeline }
                    Button("Įrašų nuotraukos", systemImage: "photo.on.rectangle.angled") { page = .gallery }
                    Button("Statistika", systemImage: "chart.bar") { page = .stats }
                    Button("Šiukšlinė", systemImage: "trash") { page = .trash }
                }
                Button("Naujas įrašas", systemImage: "square.and.pencil") { write() }
            }
        }
        .refreshable { await load() }
        .task(id: day) {
            chosen = []
            picked = []
            choosing = false
            allPhotos = false
            await load()
            // Weather and the sources of today come a little later.
            if json["refreshing"].bool {
                try? await Task.sleep(for: .seconds(7))
                if !Task.isCancelled { await load() }
            }
        }
        .navigationDestination(item: $page) { page in
            switch page {
            case .calendar: PhotoCalendarScreen(day: choice)
            case .days: DaysGalleryScreen(day: choice)
            case .timeline: TimelineScreen(day: choice)
            case .trash: TimelineScreen(day: choice, trash: true)
            case .gallery: GalleryScreen(day: choice)
            case .stats: DiaryStatsScreen()
            }
        }
    }

    // MARK: Which day

    private func show(_ day: String) {
        shown.choose(day, today: Day.today())
    }

    /// Lets the day follow the clock. An open editor and things ticked for an entry hold the page on their day.
    private func follow(back: Bool = false) {
        guard editor == nil else { return }
        let ticked = !chosen.isEmpty || !picked.isEmpty
        if ticked && !(back && shown.isLongAway()) { return }
        if back { shown.back(today: Day.today()) } else { shown.turn(today: Day.today()) }
    }

    /// A saved entry stays in sight; after one that was given up the page may go on to today.
    private func closed() {
        drafts = Drafts.diary
        if !stored { follow() }
        stored = false
    }

    private var title: String {
        guard let date = Day.date(day) else { return day }
        if day == Day.today() { return "Šiandien" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.wide).year().locale(Locale(identifier: "lt_LT")))
    }

    private func load() async {
        await answer.load("/api/diary/day", ["date": day], model: model)
    }

    /// A new entry with what is ticked on the screen.
    private func write() {
        // A page left open overnight must not take the entry to yesterday.
        follow()
        let photos = boardItems.filter { chosen.contains($0.id) }.compactMap { item -> String? in
            if case .phone(let ref) = item { return ref }
            return nil
        }
        editor = EditorSeed(day: day, photos: photos, links: Array(picked))
    }

    // MARK: The week

    private var week: some View {
        let days = json["week"].array
        return HStack(spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, item in
                let date = item["date"].string ?? ""
                let current = date == day
                Button {
                    if date <= Day.today() { withAnimation(.snappy) { show(date) } }
                } label: {
                    VStack(spacing: 3) {
                        Text(Day.date(date)?.formatted(.dateTime.weekday(.narrow).locale(Locale(identifier: "lt_LT"))) ?? "")
                            .font(.caption2)
                            .foregroundStyle(current ? Color.white.opacity(0.85) : Color.secondary)
                        Text(String(Int(date.suffix(2)) ?? 0)).font(.callout.weight(.semibold)).monospacedDigit()
                        Circle()
                            .fill((item["n"].int ?? 0) > 0 ? (current ? Color.white : Theme.accent) : Color.clear)
                            .frame(width: 5, height: 5)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(current ? Color.white : date > Day.today() ? Color.secondary : Color.primary)
                    .background(current ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(date > Day.today())
            }
        }
    }

    // MARK: The numbers of the day

    @ViewBuilder private var summary: some View {
        let stats = json["stats"]
        Card {
            HStack(spacing: 0) {
                stat(stats["sleep"].string, "miegas", "moon.fill", .indigo)
                stat(stats["recovery"].int.map(String.init), "atsigavimas", "bolt.heart.fill", Theme.band(stats["recovery"].int))
                stat(stats["steps"].double.map(Fmt.whole), "žingsniai", "figure.walk", .green)
            }
            ForEach(json["holidays"].array.compactMap { $0["name"].string ?? $0.string }, id: \.self) { name in
                Label(name, systemImage: "flag.fill").font(.subheadline).foregroundStyle(Theme.accent)
            }
            if let weather = json["weather"]["line"].string ?? json["weather"]["text"].string {
                Label(weather, systemImage: "cloud.sun").font(.subheadline)
            }
            if let rise = json["sun"]["rise"].string, let set = json["sun"]["set"].string {
                Label("Saulė \(rise)–\(set)" + (json["sun"]["length"].string.map { " · \($0)" } ?? ""), systemImage: "sunrise")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let area = json["place"]["area"].string {
                Label(area, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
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

    private static let faces = ["😞", "🙁", "😐", "🙂", "😄"]

    private var mood: some View {
        let now = json["mood"].int ?? json["mood"]["mood"].int
        return Card(title: "Nuotaika", symbol: "face.smiling", tint: Theme.amber) {
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { value in
                    Button {
                        Task { await setMood(now == value ? nil : value) }
                    } label: {
                        Text(Self.faces[value - 1])
                            .font(.system(size: now == value ? 38 : 28))
                            .opacity(now == nil || now == value ? 1 : 0.35)
                            .frame(maxWidth: .infinity)
                            .animation(.spring(duration: 0.3), value: now)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Nuotaika \(value) iš 5")
                }
            }
            .sensoryFeedback(.selection, trigger: now)
        }
    }

    private func setMood(_ value: Int?) async {
        guard let api = model.api else { return }
        do {
            try await api.send("POST", "/api/diary/mood", body: ["date": day, "mood": value.map { $0 as Any } ?? NSNull()])
            await load()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
        }
    }

    // MARK: The entries

    @ViewBuilder private var entries: some View {
        let list = json["entries"].array
        if list.isEmpty {
            Button {
                write()
            } label: {
                Card {
                    Label("Kas šią dieną buvo?", systemImage: "square.and.pencil").foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
        }
        ForEach(Array(list.enumerated()), id: \.offset) { _, entry in
            EntryCard(entry: entry) { items, index in
                viewer = ViewerSeed(items: items, start: index)
            }
            .contentShape(Rectangle())
            .onTapGesture { editor = EditorSeed(day: day, entry: entry) }
            .contextMenu {
                Button("Taisyti", systemImage: "pencil") { editor = EditorSeed(day: day, entry: entry) }
                Button("Ištrinti", systemImage: "trash", role: .destructive) { Task { await delete(entry) } }
            }
        }
    }

    private func delete(_ entry: JSON) async {
        guard let api = model.api, let id = entry["id"].int else { return }
        do {
            try await api.call("DELETE", "/api/diary/entries/\(id)")
            removed = Removed(id: id)
            await load()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko ištrinti"
        }
    }

    private func restore(_ id: Int) async {
        guard let api = model.api else { return }
        removed = nil
        do {
            try await api.call("POST", "/api/diary/entries/\(id)/restore")
            await load()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko atkurti"
        }
    }

    /// New entries that were begun and not saved, whatever day the screen shows.
    @ViewBuilder private var unfinished: some View {
        ForEach(drafts, id: \.day) { draft in
            Button {
                editor = EditorSeed(day: draft.day)
            } label: {
                Card(title: "Juodraštis · " + TaskItem.short(draft.day), symbol: "pencil", tint: Theme.amber) {
                    Text([draft.title, draft.text].first { !$0.isEmpty } ?? "Neišsaugotas įrašas").lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: The board of the day

    /// Everything the phone shot that day: photos, videos, screenshots.
    private var boardItems: [MediaRef] {
        var items: [MediaRef] = []
        for item in json["feed"].array {
            items += item["photos"].array.compactMap { $0.string }.map { MediaRef.phone($0) }
            items += item["videos"].array.compactMap { video in video["ref"].string.map { MediaRef.video($0, length: video["dur"].string) } }
        }
        return items
    }

    @ViewBuilder private var board: some View {
        let items = boardItems
        if !items.isEmpty {
            Card {
                HStack {
                    Label("Dienos lenta", systemImage: "square.grid.3x3.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if choosing && !chosen.isEmpty {
                        Button("Į įrašą (\(chosen.count))") { write() }.buttonStyle(.borderedProminent).controlSize(.small)
                    }
                    Button(choosing ? "Baigti" : "Pasirinkti") {
                        withAnimation {
                            choosing.toggle()
                            if !choosing { chosen = [] }
                        }
                    }
                    .controlSize(.small)
                }
                let shown = allPhotos ? items : Array(items.prefix(12))
                MediaBoard(items: shown, choosing: choosing, chosen: $chosen) { index in
                    viewer = ViewerSeed(items: items, start: index)
                }
                if items.count > shown.count {
                    Button("Rodyti visas (\(items.count))") { withAnimation { allPhotos = true } }.font(.subheadline)
                }
            }
        }
    }

    // MARK: The places

    private struct Stop: Identifiable {
        let id: Int
        let name: String
        let place: CLLocationCoordinate2D
    }

    @ViewBuilder private var map: some View {
        let track = json["place"]["track"].array.compactMap { point -> CLLocationCoordinate2D? in
            guard let lat = point[0].double, let lon = point[1].double else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        let stops = json["place"]["stops"].array.enumerated().compactMap { index, stop -> Stop? in
            guard let lat = stop["lat"].double, let lon = stop["lon"].double else { return nil }
            let name = stop["name"].string ?? stop["area"].string ?? (stop["home"].bool ? "Namai" : "\(index + 1)")
            return Stop(id: index, name: name, place: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
        if !stops.isEmpty || track.count > 1 {
            Card(title: "Vietos", symbol: "map.fill", tint: .green) {
                Map(initialPosition: .automatic) {
                    if track.count > 1 { MapPolyline(coordinates: track).stroke(Theme.accent, lineWidth: 3) }
                    ForEach(stops) { stop in
                        Marker(stop.name, coordinate: stop.place).tint(Theme.accent)
                    }
                }
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .id(day)
                ForEach(stops.prefix(6)) { stop in
                    let item = json["place"]["stops"][stop.id]
                    HStack {
                        Text(stop.name).font(.subheadline)
                        Spacer()
                        Text([item["time"].string, item["km"].double.map { Fmt.number($0, digits: 1) + " km" }].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: What gathered by itself

    @ViewBuilder private var feed: some View {
        let items = json["feed"].array
        if !items.isEmpty {
            Card {
                HStack {
                    Label("Iš šios dienos", systemImage: "list.bullet.below.rectangle").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if !picked.isEmpty {
                        Button("Į įrašą (\(picked.count))") { write() }.buttonStyle(.borderedProminent).controlSize(.small)
                    }
                }
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Divider() }
                    FeedRow(item: item, picked: $picked)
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
                        if let date = item["date"].string ?? item["local_date"].string { withAnimation { show(date) } }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text([item["date"].string ?? item["local_date"].string, item["years"].int.map { "prieš \($0) m." }].compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            if let title = item["title"].string { Text(title).font(.subheadline.weight(.semibold)) }
                            if let text = item["text"].string ?? item["body"].string { Text(text).font(.subheadline).lineLimit(4) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// One thing the day gathered; the plus takes it into the next entry.
private struct FeedRow: View {
    let item: JSON
    @Binding var picked: Set<String>
    @State private var open = false

    var body: some View {
        let key = item["key"].string ?? ""
        let details = item["details"].array.compactMap { $0.string }
        VStack(alignment: .leading, spacing: 6) {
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
                if !key.isEmpty && item["pick"] != .bool(false) {
                    Button {
                        if picked.contains(key) { picked.remove(key) } else { picked.insert(key) }
                    } label: {
                        Image(systemName: picked.contains(key) ? "checkmark.circle.fill" : "plus.circle")
                            .font(.title3)
                            .foregroundStyle(picked.contains(key) ? Color.green : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pridėti prie įrašo")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if !details.isEmpty { withAnimation(.snappy) { open.toggle() } } }
            if open {
                ForEach(Array(details.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.footnote).foregroundStyle(.secondary).padding(.leading, 36)
                }
            }
        }
    }
}

/// An entry as the day shows it.
struct EntryCard: View {
    let entry: JSON
    let open: ([MediaRef], Int) -> Void
    @State private var none: Set<String> = []

    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                if let title = entry["title"].string { Text(title).font(.headline) }
                Spacer()
                if let rating = entry["rating"].int, rating > 0 {
                    Text(String(repeating: "★", count: rating)).font(.footnote).foregroundStyle(Theme.amber)
                }
                if let time = entry["local_time"].string { Text(time).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
            }
            if let body = entry["body"].string {
                Text(body)
            }
            let media = entry["media"].array.compactMap { $0["id"].string }.map { MediaRef.saved($0) }
            if !media.isEmpty {
                MediaBoard(items: media, chosen: $none) { open(media, $0) }
            }
            ForEach(Array(entry["links"].array.enumerated()), id: \.offset) { _, link in
                Label([link["title"].string, link["meta"].string].compactMap { $0 }.joined(separator: " · "), systemImage: Theme.symbol(link["icon"].string))
                    .font(.footnote)
                    .foregroundStyle(Theme.tone(link["tone"].string))
            }
            let labels = entry["tags"].array.compactMap { $0.string }.map { "#\($0)" } + entry["people"].array.compactMap { $0.string }.map { "@\($0)" }
            if !labels.isEmpty {
                Text(labels.joined(separator: "  ")).font(.footnote).foregroundStyle(Theme.accent)
            }
            if let place = entry["place"].string {
                Label(place, systemImage: "mappin").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
