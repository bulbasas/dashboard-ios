import DashKit
import PhotosUI
import SwiftUI

/// What the editor opens with: an entry to change, or a day with the things ticked for a new one.
struct EditorSeed: Identifiable {
    let id = UUID()
    let day: String
    var entry: JSON = .null
    var photos: [String] = []
    var links: [String] = []
}

/// Writes or changes an entry: text, pictures, rating, tags, people, place, the things of the day.
struct EntryEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Read in the body, so a return to the app after midnight shows the date of the entry.
    @Environment(\.scenePhase) private var scene
    let seed: EditorSeed
    let saved: () async -> Void

    @State private var title = ""
    @State private var text = ""
    @State private var hasTime = false
    @State private var time = Date()
    @State private var rating = 0
    @State private var tags = ""
    @State private var people = ""
    @State private var place = ""
    @State private var media: [MediaRef] = []
    @State private var links: [(key: String, title: String)] = []
    @State private var picks: [PhotosPickerItem] = []
    @State private var uploading = 0
    @State private var busy = false
    @State private var problem: String?
    @State private var viewer: ViewerSeed?
    @State private var none: Set<String> = []
    /// The same for every try, so a repeat after a lost answer makes no second entry.
    @State private var clientID = UUID().uuidString.lowercased()
    @FocusState private var typing: Bool

    private var entryID: Int? { seed.entry["id"].int }

    private var empty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.trimmingCharacters(in: .whitespaces).isEmpty && media.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Antraštė", text: $title).font(.headline)
                    TextField("Kas šią dieną buvo?", text: $text, axis: .vertical)
                        .lineLimit(6...40)
                        .focused($typing)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let problem { Text(problem).foregroundStyle(.red) }
                        if entryID == nil, scene == .active, seed.day != Day.today() { Text("Įrašas bus išsaugotas prie \(seed.day) dienos") }
                    }
                }
                Section("Nuotraukos") {
                    if !media.isEmpty {
                        MediaBoard(items: media, chosen: $none) { viewer = ViewerSeed(items: media, start: $0) }
                        ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                            HStack {
                                MediaTile(item: item).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
                                Text("Nuotrauka \(index + 1)").foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { media.remove(atOffsets: $0) }
                        .onMove { media.move(fromOffsets: $0, toOffset: $1) }
                    }
                    PhotosPicker(selection: $picks, maxSelectionCount: 20, matching: .images) {
                        Label(uploading > 0 ? "Keliama: \(uploading)" : "Pridėti nuotraukų", systemImage: "photo.badge.plus")
                    }
                    .disabled(uploading > 0)
                }
                Section("Apie įrašą") {
                    HStack {
                        Text("Įvertinimas")
                        Spacer()
                        ForEach(1...5, id: \.self) { value in
                            Image(systemName: value <= rating ? "star.fill" : "star")
                                .foregroundStyle(value <= rating ? Theme.amber : Color.secondary)
                                .onTapGesture { withAnimation(.snappy) { rating = rating == value ? 0 : value } }
                                .accessibilityLabel("\(value) iš 5")
                        }
                    }
                    Toggle("Laikas", isOn: $hasTime.animation())
                    if hasTime { DatePicker("Kada", selection: $time, displayedComponents: .hourAndMinute) }
                    LabeledContent("Žymos") { TextField("darbas, kelionė", text: $tags).multilineTextAlignment(.trailing).textInputAutocapitalization(.never) }
                    LabeledContent("Žmonės") { TextField("vardai per kablelį", text: $people).multilineTextAlignment(.trailing) }
                    LabeledContent("Vieta") { TextField("kur", text: $place).multilineTextAlignment(.trailing) }
                }
                .environment(\.locale, Locale(identifier: "lt_LT"))
                if !links.isEmpty {
                    Section("Iš dienos") {
                        ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                            Label(link.title, systemImage: "link")
                        }
                        .onDelete { links.remove(atOffsets: $0) }
                    }
                }
                if entryID != nil {
                    Section {
                        Button("Grąžinti ankstesnę versiją", systemImage: "arrow.uturn.backward") { Task { await act("POST", "undo") } }
                        Button("Ištrinti įrašą", systemImage: "trash", role: .destructive) { Task { await act("DELETE", nil) } }
                    }
                }
            }
            .navigationTitle(entryID == nil ? (seed.day == Day.today() ? "Naujas įrašas" : seed.day) : "Įrašas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Atšaukti") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Išsaugoti") { Task { await save() } }.disabled(busy || uploading > 0 || empty)
                }
            }
            .onAppear(perform: fill)
            .onChange(of: picks) { _, items in
                guard !items.isEmpty else { return }
                picks = []
                Task { await upload(items) }
            }
            .fullScreenCover(item: $viewer) { MediaViewer(seed: $0) }
            .interactiveDismissDisabled(!empty)
        }
    }

    private func fill() {
        let entry = seed.entry
        guard title.isEmpty, text.isEmpty, media.isEmpty else { return }
        title = entry["title"].string ?? ""
        text = entry["body"].string ?? ""
        rating = entry["rating"].int ?? 0
        tags = entry["tags"].array.compactMap { $0.string }.joined(separator: ", ")
        people = entry["people"].array.compactMap { $0.string }.joined(separator: ", ")
        place = entry["place"].string ?? ""
        media = entry["media"].array.compactMap { $0["id"].string }.map { MediaRef.saved($0) } + seed.photos.map { MediaRef.phone($0) }
        links = entry["links"].array.compactMap { link in link["key"].string.map { (key: $0, title: link["title"].string ?? $0) } }
            + seed.links.map { (key: $0, title: Self.name(of: $0)) }
        if let clock = entry["local_time"].string {
            let parts = clock.split(separator: ":").compactMap { Int($0) }
            if parts.count >= 2, let exact = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date()) {
                time = exact
                hasTime = true
            }
        } else if entryID == nil && seed.day == Day.today() {
            hasTime = true
        }
        typing = entryID == nil
    }

    /// "toggl:2026-12-09" as a word a person reads.
    private static func name(of key: String) -> String {
        switch key.split(separator: ":").first.map(String.init) {
        case "activity": return "Treniruotė"
        case "photos": return "Dienos nuotraukos"
        case "screens": return "Ekrano kopijos"
        case "event": return "Kalendoriaus įvykis"
        case "toggl": return "Laikas (Toggl)"
        case "tasks": return "Atliktos užduotys"
        case "food": return "Maistas"
        default: return "Dienos įvykis"
        }
    }

    /// The server takes JPEG, PNG, WebP and GIF: what the phone keeps as HEIC goes as JPEG, no wider than 4000 points.
    private func upload(_ items: [PhotosPickerItem]) async {
        guard let api = model.api else { return }
        uploading = items.count
        defer { uploading = 0 }
        for item in items {
            defer { uploading -= 1 }
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                problem = "Kai kurių nuotraukų nepavyko perskaityti"
                continue
            }
            let side = max(image.size.width, image.size.height) * image.scale
            let small = side > 4000 ? image.preparingThumbnail(of: CGSize(width: image.size.width * 4000 / side, height: image.size.height * 4000 / side)) ?? image : image
            guard let jpeg = small.jpegData(compressionQuality: 0.88) else { continue }
            do {
                let answer = try await api.upload("/api/diary/media", data: jpeg, filename: "iphone-\(Int(Date().timeIntervalSince1970)).jpg")
                if let id = answer["media"]["id"].string, !media.contains(.saved(id)) { media.append(.saved(id)) }
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko įkelti nuotraukos"
            }
        }
    }

    private static func names(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#@")) }.filter { !$0.isEmpty }
    }

    private func save() async {
        guard let api = model.api, !busy else { return }
        busy = true
        defer { busy = false }
        let changing = entryID != nil
        var body: [String: Any] = ["body": text.trimmingCharacters(in: .whitespacesAndNewlines)]
        func put(_ key: String, _ value: String) {
            if !value.isEmpty { body[key] = value } else if changing { body[key] = NSNull() }
        }
        put("title", title.trimmingCharacters(in: .whitespaces))
        put("place", place.trimmingCharacters(in: .whitespaces))
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        put("time", hasTime ? String(format: "%02d:%02d", clock.hour ?? 0, clock.minute ?? 0) : "")
        if rating > 0 { body["rating"] = rating } else if changing { body["rating"] = NSNull() }
        body["tags"] = Self.names(tags)
        body["people"] = Self.names(people)
        body["links"] = links.map(\.key)
        body["media"] = media.compactMap { item -> String? in
            if case .saved(let id) = item { return id }
            return nil
        }
        let phone = media.compactMap { item -> String? in
            if case .phone(let ref) = item { return ref }
            return nil
        }
        if !phone.isEmpty { body["photos"] = phone }
        do {
            if let entryID {
                if let stamp = seed.entry["updated_at"].string { body["if_updated_at"] = stamp }
                try await api.send("PATCH", "/api/diary/entries/\(entryID)", body: body)
            } else {
                body["date"] = seed.day
                body["client_id"] = clientID
                try await api.send("POST", "/api/diary/entries", body: body)
            }
            await saved()
            dismiss()
        } catch APIError.server(409, _) {
            problem = "Įrašas pakeistas kitur. Uždaryk ir atidaryk iš naujo."
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
        }
    }

    /// Undo or delete: both end with the day reloaded.
    private func act(_ method: String, _ action: String?) async {
        guard let api = model.api, let entryID else { return }
        do {
            try await api.call(method, "/api/diary/entries/\(entryID)" + (action.map { "/" + $0 } ?? ""))
            await saved()
            dismiss()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko"
        }
    }
}
