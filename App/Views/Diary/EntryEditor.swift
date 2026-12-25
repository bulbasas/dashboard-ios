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

/// How the editor ended: the screen under it reloads, and more, only after the editor has closed.
enum EditorEnd: Equatable {
    /// A new entry of that day.
    case created(String)
    /// A saved entry was changed, here or somewhere else.
    case changed
    case deleted(Int)
}

/// Writes or changes an entry: text, pictures, rating, tags, people, place, the things of the day.
struct EntryEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Read in the body, so a return to the app after midnight shows the date of the entry.
    @Environment(\.scenePhase) private var scene
    let seed: EditorSeed
    let ended: (EditorEnd) -> Void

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
    /// What the editor opened with, to see what was changed. A draft brought back counts as a change.
    @State private var start: DiaryDraft?
    @State private var leaving = false
    /// Saved or thrown away: there is no draft to keep any more.
    @State private var finished = false
    /// Changes of this entry that were typed over another version of it: the person says which to take.
    @State private var older: DiaryDraft?
    /// Pictures of an old draft the server has already thrown away.
    @State private var lost: [String] = []
    @State private var asksWithout = false

    private var entryID: Int? { seed.entry["id"].int }

    /// Everything on the form as it is now.
    private var draft: DiaryDraft {
        var draft = DiaryDraft(day: seed.day, clientID: clientID, entry: entryID, stamp: seed.entry["updated_at"].string)
        draft.title = title
        draft.text = text
        draft.time = hasTime ? clock : nil
        draft.rating = rating
        draft.tags = tags
        draft.people = people
        draft.place = place
        draft.media = media.map(\.id)
        draft.links = links.map { DiaryDraft.Link(key: $0.key, title: $0.title) }
        return draft
    }

    private var dirty: Bool {
        guard let start else { return false }
        if uploading > 0 { return true }
        let now = draft
        return now != start && (entryID != nil || !now.isEmpty)
    }

    private var clock: String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    private var empty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.trimmingCharacters(in: .whitespaces).isEmpty && media.isEmpty
    }

    var body: some View {
        NavigationStack {
            titled
                .askToDiscard($leaving, message: question, keep: waits, discard: { discard() })
        }
        .interactiveDismissDisabled(dirty || busy)
        // The draft goes to the disk when the typing stops, when the app leaves the screen and when the editor closes.
        .task(id: draft) {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { keep() }
        }
        .onChange(of: scene) { _, now in
            if now != .active { keep() }
        }
        .onDisappear { keep() }
    }

    private var question: String { uploading > 0 ? Self.uploadingText : Self.unsavedText }

    /// Pictures on their way are not in a draft yet, so then it cannot wait.
    private var waits: (@MainActor () -> Void)? {
        if uploading > 0 { return nil }
        return { later() }
    }

    private func discard() {
        finished = true
        Drafts.diary.drop(draft)
        dismiss()
    }

    private static let unsavedText = "Tai, kas parašyta, dar neišsaugota."
    private static let uploadingText = "Nuotraukos dar keliamos. Palik juodraštį tik tada, kai jos bus įkeltos: dabar jos dingtų."

    private var titled: some View {
        form
            .navigationTitle(heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Atšaukti") {
                        if dirty { leaving = true } else { dismiss() }
                    }
                    .disabled(busy)
                }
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
            .alert("Yra neišsaugotų pakeitimų", isPresented: Binding(get: { older != nil }, set: { _ in })) {
                Button("Naudoti juodraštį") {
                    if let older { restore(older) }
                    older = nil
                }
                Button("Išmesti juodraštį", role: .destructive) {
                    if let older { Drafts.diary.drop(older) }
                    older = nil
                }
            } message: {
                Text(Self.olderText(older))
            }
    }

    private static func olderText(_ draft: DiaryDraft?) -> String {
        let words = "Nuo to laiko įrašas pakeistas kitur. Jei juodraštį naudosi ir išsaugosi, jis pakeis naujesnę versiją."
        guard let draft, !draft.text.isEmpty else { return words }
        return words + "\n\n" + String(draft.text.prefix(160))
    }

    private var heading: String {
        if entryID != nil { return "Įrašas" }
        return seed.day == Day.today() ? "Naujas įrašas" : seed.day
    }

    private var form: some View {
        Form {
            words
            pictures
            about
            fromTheDay
            if entryID != nil { changes }
        }
        // What is typed while the entry is on its way would be lost with the closing editor.
        .disabled(busy)
        .alert("Nuotraukų serveryje nebėra", isPresented: $asksWithout) {
            Button("Išsaugoti be jų") { Task { await saveWithoutLost() } }
            Button("Dar palaukti", role: .cancel) {}
        } message: {
            Text("Juodraštis senas, ir serveris jau ištrynė dalį jo nuotraukų (\(lost.count)). Tekstas ir kitos nuotraukos liks.")
        }
    }

    private var words: some View {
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
    }

    private var pictures: some View {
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
    }

    private var about: some View {
        Section("Apie įrašą") {
            stars
            Toggle("Laikas", isOn: $hasTime.animation())
            if hasTime { DatePicker("Kada", selection: $time, displayedComponents: .hourAndMinute) }
            LabeledContent("Žymos") { TextField("darbas, kelionė", text: $tags).multilineTextAlignment(.trailing).textInputAutocapitalization(.never) }
            LabeledContent("Žmonės") { TextField("vardai per kablelį", text: $people).multilineTextAlignment(.trailing) }
            LabeledContent("Vieta") { TextField("kur", text: $place).multilineTextAlignment(.trailing) }
        }
        .environment(\.locale, Locale(identifier: "lt_LT"))
    }

    private var stars: some View {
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
    }

    @ViewBuilder private var fromTheDay: some View {
        if !links.isEmpty {
            Section("Iš dienos") {
                ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                    Label(link.title, systemImage: "link")
                }
                .onDelete { links.remove(atOffsets: $0) }
            }
        }
    }

    private var changes: some View {
        Section {
            Button("Grąžinti ankstesnę versiją", systemImage: "arrow.uturn.backward") { Task { await act("POST", "undo") } }
                .disabled(dirty)
            Button("Ištrinti įrašą", systemImage: "trash", role: .destructive) { Task { await act("DELETE", nil) } }
        }
    }

    /// Closes and leaves the draft for another time.
    private func later() {
        keep()
        dismiss()
    }

    private func keep() {
        switch DraftStep.next(opened: start != nil && older == nil, finished: finished, changed: dirty) {
        case .keep: Drafts.diary.keep(draft)
        case .drop: Drafts.diary.drop(draft)
        case .wait: break
        }
    }

    private func fill() {
        let entry = seed.entry
        guard start == nil else { return }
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
            setTime(clock)
        } else if entryID == nil && seed.day == Day.today() {
            hasTime = true
        }
        start = draft
        if let entryID {
            // Over another version of the entry the changes come back only when the person says so.
            if let old = Drafts.diary.draft(entry: entryID) {
                if old.stamp == entry["updated_at"].string { restore(old) } else { older = old }
            }
        } else if let old = Drafts.diary.draft(for: seed.day) {
            restore(old)
        }
        typing = entryID == nil
    }

    private func setTime(_ clock: String) {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2, let exact = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date()) else { return }
        time = exact
        hasTime = true
    }

    /// The draft comes back. What is ticked on the screen now joins the one of a new entry;
    /// in a saved entry the pictures and links of the draft are all there is, the rest was taken out.
    private func restore(_ old: DiaryDraft) {
        clientID = old.clientID
        title = old.title
        text = old.text
        hasTime = false
        if let clock = old.time { setTime(clock) }
        rating = old.rating
        tags = old.tags
        people = old.people
        place = old.place
        let pictures = old.media.compactMap { MediaRef(id: $0) }
        let things = old.links.map { (key: $0.key, title: $0.title) }
        if entryID == nil {
            let known = Set(old.links.map(\.key))
            media = pictures + media.filter { !pictures.contains($0) }
            links = things + links.filter { !known.contains($0.key) }
        } else {
            media = pictures
            links = things
        }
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

    /// The fields for the server; a change also says which ones were emptied.
    private func fields(changing: Bool) -> [String: Any] {
        var body: [String: Any] = ["body": text.trimmingCharacters(in: .whitespacesAndNewlines)]
        func put(_ key: String, _ value: String) {
            if !value.isEmpty { body[key] = value } else if changing { body[key] = NSNull() }
        }
        put("title", title.trimmingCharacters(in: .whitespaces))
        put("place", place.trimmingCharacters(in: .whitespaces))
        put("time", hasTime ? clock : "")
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
        return body
    }

    private func change(_ id: Int, stamp: String?, api: API) async throws {
        var body = fields(changing: true)
        if let stamp { body["if_updated_at"] = stamp }
        try await api.send("PATCH", "/api/diary/entries/\(id)", body: body)
    }

    private func create(api: API) async throws -> EntryAnswer {
        var body = fields(changing: false)
        body["date"] = seed.day
        body["client_id"] = clientID
        return EntryAnswer(try await api.send("POST", "/api/diary/entries", body: body))
    }

    private func save() async {
        guard let api = model.api, !busy else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            if let entryID {
                try await change(entryID, stamp: seed.entry["updated_at"].string, api: api)
            } else {
                var answer = try await create(api: api)
                if answer == .anew {
                    clientID = UUID().uuidString.lowercased()
                    answer = try await create(api: api)
                }
                if case .change(let id, let stamp) = answer { try await change(id, stamp: stamp, api: api) }
            }
            finished = true
            Drafts.diary.drop(draft)
            ended(entryID == nil ? .created(seed.day) : .changed)
            dismiss()
        } catch APIError.server(409, _) {
            // The day under the editor reloads when it closes, so the next opening has the new version.
            if entryID != nil { ended(.changed) }
            problem = entryID == nil ? "Įrašas tuo metu pakeistas kitur. Bandyk išsaugoti dar kartą."
                : "Įrašas pakeistas kitur. Uždaryk, palik juodraštį ir atidaryk iš naujo."
        } catch APIError.server(404, let message) {
            lost = await missing(api)
            if lost.isEmpty { problem = message ?? "Nepavyko išsaugoti" } else { asksWithout = true }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
        }
    }

    /// The pictures of the form the server has no more: one that waited in a draft for days is swept away there.
    private func missing(_ api: API) async -> [String] {
        let attached = Set(start?.media ?? [])
        var gone: [String] = []
        for item in media where !attached.contains(item.id) {
            guard case .saved = item else { continue }
            do {
                _ = try await api.get(item.path, ["s": "t"])
            } catch APIError.server(404, _) {
                gone.append(item.id)
            } catch {
                // Not known: the picture stays.
            }
        }
        return gone
    }

    private func saveWithoutLost() async {
        media.removeAll { lost.contains($0.id) }
        lost = []
        if empty {
            problem = "Be tų nuotraukų įrašas tuščias. Parašyk ką nors arba pridėk nuotraukas iš naujo."
        } else {
            await save()
        }
    }

    /// Undo or delete of a saved entry.
    private func act(_ method: String, _ action: String?) async {
        guard let api = model.api, let entryID, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.call(method, "/api/diary/entries/\(entryID)" + (action.map { "/" + $0 } ?? ""))
            finished = true
            Drafts.diary.drop(entry: entryID)
            ended(method == "DELETE" ? .deleted(entryID) : .changed)
            dismiss()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko"
        }
    }
}
