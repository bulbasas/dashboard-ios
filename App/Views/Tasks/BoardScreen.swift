import DashKit
import SwiftUI

/// What the board showed last time.
enum BoardChoice {
    static let queue = "board.queue"
    static let mine = "board.project.me"
    static let claude = "board.project.claude"

    static func forget() {
        for key in [queue, mine, claude] { UserDefaults.standard.removeObject(forKey: key) }
    }
}

/// The board of the tab: one queue at a time, all projects or one.
struct BoardScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    @AppStorage(BoardChoice.queue) private var queueName = BoardQueue.me.rawValue
    @AppStorage(BoardChoice.mine) private var mine = ""
    @AppStorage(BoardChoice.claude) private var claude = ""
    @State private var projects = Resource()

    private var queue: BoardQueue { queueName == BoardQueue.claude.rawValue ? .claude : .me }
    private var chosen: ProjectFilter { ProjectFilter(saved: queue == .claude ? claude : mine).fitting(center.features) }

    var body: some View {
        BoardView(queue: queue, filter: chosen) { cards in
            HStack(spacing: 10) {
                Picker("Eilė", selection: $queueName) {
                    Text("Mano").tag(BoardQueue.me.rawValue)
                    Text("Claude").tag(BoardQueue.claude.rawValue)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 170)
                Spacer(minLength: 0)
                filterMenu(cards)
            }
            .padding(.horizontal, 16)
        }
        // Another queue is another board: nothing of the first one stays on the screen.
        .id(queue)
        .task(id: center.version) { await projects.load(TaskCalls.projects, model: model) }
    }

    private func filterMenu(_ cards: [BoardCard]) -> some View {
        let chosen = chosen
        let options = ProjectFilter.options(cards, projects: ProjectInfo.list(projects.json), chosen: chosen)
        let title = options.first { $0.filter == chosen }?.title ?? "Visi projektai"
        return Menu {
            Picker("Projektas", selection: Binding(get: { chosen }, set: { choose($0) })) {
                Text("Visi projektai").tag(ProjectFilter.all)
                ForEach(options) { option in
                    Text(option.count > 0 ? "\(option.title) (\(option.count))" : option.title).tag(option.filter)
                }
            }
        } label: {
            Label(title, systemImage: chosen == .all ? "folder" : "folder.fill")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Projektas: \(title)")
    }

    private func choose(_ filter: ProjectFilter) {
        if queue == .claude { claude = filter.saved } else { mine = filter.saved }
    }
}

/// The board of one project: the owner's tasks and the ones of Claude together.
struct ProjectBoard: View {
    let id: Int
    let title: String

    var body: some View {
        BoardView(queue: .all, filter: .project(id)) { _ in EmptyView() }
            .page()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Columns by status: one fills the screen, the neighbours look in from the sides.
private struct BoardView<Header: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    let queue: BoardQueue
    let filter: ProjectFilter
    @ViewBuilder let header: ([BoardCard]) -> Header

    @State private var board = Resource()
    /// The same out of the lists, for a server without a board.
    @State private var open = Resource()
    @State private var closed = Resource()
    @State private var overview = Resource()
    @State private var shown: BoardColumn? = .todo
    @State private var question: Question?
    /// A finger moved the columns: nothing else does then.
    @State private var touched = false
    /// The card under the finger: only the columns that take it light up.
    @State private var lifted: BoardCard?
    /// A card that found no place among the ones being done.
    @State private var crowded: Crowded?

    struct Question: Identifiable {
        let card: BoardCard
        let column: BoardColumn
        var id: String { "\(card.id)-\(column.rawValue)" }
    }

    private struct Crowded {
        let card: BoardCard
        let refusal: Refusal
    }

    private struct Wanted: Equatable {
        let version: Int
        let project: Int?
    }

    /// The server picks a linked project itself: the closed tasks shown are then all of that project.
    private var project: Int? {
        switch filter {
        case .project(let id): return id
        case .none: return 0
        default: return nil
        }
    }

    /// The board of the server is not there, or there is nothing of it to show.
    private var usesLists: Bool { board.unsupported || board.json.isNull }

    private var data: BoardData {
        usesLists ? BoardData(open: open.json, closed: closed.json) : BoardData(board: board.json)
    }

    var body: some View {
        let data = data
        // Without the list of the closed a card just moved there would be nowhere.
        let strays = usesLists && closed.problem != nil ? center.moves.missing(from: data.cards, queue) : []
        let cards = (data.cards + strays).filter { !center.hides($0.id) }
        let source = usesLists ? open : board
        let lanes = Board.lanes(cards, queue: queue, features: center.features, filter: filter, moves: center.moves)
        VStack(spacing: 8) {
            header(cards)
            if queue == .claude && !center.features.claude || open.unsupported {
                missing
            } else if source.json.isNull {
                waiting
            } else {
                if source.problem != nil {
                    Freshness(resource: source).padding(.horizontal, 16)
                } else if usesLists && closed.problem != nil {
                    Label("Atliktų atnaujinti nepavyko", systemImage: "wifi.slash").font(.footnote).foregroundStyle(.secondary)
                }
                ColumnStrip(lanes: lanes, shown: $shown, takes: takes, drop: drop)
                columns(lanes, data.hidden)
            }
        }
        .padding(.top, 4)
        .task(id: Wanted(version: center.version, project: project)) { await load() }
        .sheet(item: $question) { question in
            MoveSheet(question: question).environment(center)
        }
        .confirmationDialog("Kurią grąžinti į „Daryti“?", isPresented: Binding(get: { crowded != nil }, set: { if !$0 { crowded = nil } }), titleVisibility: .visible, presenting: crowded) { crowded in
            // The server counts the card itself among the ones being done.
            ForEach(crowded.refusal.choices.filter { $0.id != crowded.card.id }) { choice in
                Button(choice.title) { send(crowded.card, .doing, .object(["status": .string("doing"), "pause_id": .number(Double(choice.id))])) }
            }
            Button("Palikti kaip yra", role: .cancel) {}
        } message: { crowded in
            Text(crowded.refusal.text)
        }
    }

    private func columns(_ lanes: [BoardLane], _ hidden: [BoardColumn: Int]) -> some View {
        ScrollViewReader { reader in
            strip(lanes, hidden)
                // The position a scroll view is born with is not always kept: the column named above has to be the one below.
                .task(id: lanes.map(\.column)) {
                    #if DEBUG
                    if Demo.screen == "waiting" { shown = .waiting }
                    #endif
                    if !lanes.contains(where: { $0.column == shown }) { shown = .todo }
                    let wanted = shown
                    touched = false
                    for pause in [0, 80, 300] {
                        try? await Task.sleep(for: .milliseconds(pause))
                        guard !Task.isCancelled, !touched, shown == wanted else { return }
                        reader.scrollTo(wanted, anchor: .center)
                    }
                }
        }
    }

    private func strip(_ lanes: [BoardLane], _ hidden: [BoardColumn: Int]) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(lanes) { lane in
                    LaneView(lane: lane, queue: queue, hidden: hidden[lane.column] ?? 0, hidesProject: queue == .all, shown: $shown,
                             open: { center.opened = $0.id }, move: move, lift: { lifted = $0 }, takes: takes, drop: drop, refresh: load)
                        // The margins at the sides are what shows of the neighbours.
                        .containerRelativeFrame(.horizontal)
                        .id(lane.column)
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 26, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $shown, anchor: .center)
        .onScrollPhaseChange { _, phase in
            if phase == .tracking || phase == .interacting { touched = true }
        }
        .scrollIndicators(.hidden)
    }

    private var missing: some View {
        ContentUnavailableView("Šis serveris lentos dar nepalaiko", systemImage: "rectangle.split.3x1",
                               description: Text(queue == .claude ? "Claude eilė atsiras, kai serveris bus atnaujintas. Tavo užduotys veikia kaip iki šiol." : "Lenta atsiras, kai serveris bus atnaujintas."))
    }

    @ViewBuilder private var waiting: some View {
        if let problem = open.problem, !open.loading {
            ContentUnavailableView {
                Label("Lentos parodyti nepavyko", systemImage: "wifi.slash")
            } description: {
                Text(problem)
            } actions: {
                Button("Bandyti dar kartą") { Task { await load() } }.buttonStyle(.glass)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func load() async {
        let call = TaskCalls.board(queue, project: self.project)
        if let version = await center.refresh([board], { await board.load(call, model: model) }), board.asks(call) {
            center.landed(version, data.cards.map(\.id))
        }
        // Another filter was chosen meanwhile: its own load does the rest.
        guard !Task.isCancelled, board.asks(call) else { return }
        if !usesLists {
            center.learn(board: true)
            #if DEBUG
            if Demo.screen == "move", question == nil, let card = data.cards.first(where: { $0.column == .todo }) { question = Question(card: card, column: .waiting) }
            #endif
            return
        }
        if board.unsupported { center.learn(board: false) }
        // The lists cannot be asked for "in no project": that is picked on the phone.
        let picked = self.project == 0 ? nil : self.project
        let began = Date()
        let version = await center.refresh([open, closed]) {
            async let a: Void = open.load(TaskCalls.open(queue, project: picked), pages: true, model: model)
            async let b: Void = closed.load(TaskCalls.closed(queue, project: picked), model: model)
            async let c: Void = overview.load(TaskCalls.overview, model: model)
            _ = await (a, b, c)
        }
        guard !Task.isCancelled, board.asks(call) else { return }
        if let version { center.landed(version, data.cards.map(\.id)) }
        center.learn(overview: overview.json, fresh: overview.isFresh(since: began))
    }

    private func takes(_ column: BoardColumn) -> Bool {
        guard let lifted else { return true }
        return Board.targets(lifted, from: center.moves.column(of: lifted), center.features).contains(column)
    }

    /// A card let go over a column.
    private func drop(_ tickets: [String], _ column: BoardColumn) -> Bool {
        guard let id = tickets.first.flatMap(BoardCard.id(ofTicket:)), let card = data.cards.first(where: { $0.id == id }).map(center.moves.latest) else { return false }
        move(card, column)
        return true
    }

    private func move(_ card: BoardCard, _ column: BoardColumn) {
        guard !center.moves.isBusy(card.id) else { return }
        switch Board.step(card, from: center.moves.column(of: card), to: column, center.features) {
        case .nothing: break
        case .refused(let why): center.problem = why
        case .ask: question = Question(card: card, column: column)
        case .send(let fields): send(card, column, fields)
        }
    }

    private func send(_ card: BoardCard, _ column: BoardColumn, _ fields: JSON) {
        Task {
            switch await center.move(card, to: column, fields, model: model) {
            case .done: break
            case .failed(let why), .stale(_, let why): center.problem = why
            case .full(let refusal): crowded = Crowded(card: card, refusal: refusal)
            }
        }
    }

    /// Asks before the move: what is waited for, or what came out of it.
    private struct MoveSheet: View {
        @Environment(AppModel.self) private var model
        @Environment(TaskCenter.self) private var center
        @Environment(\.dismiss) private var dismiss
        let question: Question
        /// The card the answer is about. A change made elsewhere is taken over only after it was shown.
        @State private var card: BoardCard
        @State private var text: String
        @State private var busy = false
        @State private var problem: String?
        @FocusState private var typing: Bool

        init(question: Question) {
            self.question = question
            _card = State(initialValue: question.card)
            _text = State(initialValue: (question.column == .waiting ? question.card.waitingOn : question.card.result) ?? "")
        }

        var body: some View {
            let waiting = question.column == .waiting
            let answer = Board.answer(question.column, text)
            NavigationStack {
                Form {
                    Section {
                        TextField(waiting ? "Ko arba kieno laukiama" : "Rezultatas (nebūtina)", text: $text, axis: .vertical)
                            .lineLimit(2...8)
                            .focused($typing)
                    } header: {
                        Text([question.card.number, question.card.title].compactMap { $0 }.joined(separator: " · ")).textCase(nil).lineLimit(3)
                    } footer: {
                        if let problem { Text(problem).foregroundStyle(.red) }
                    }
                }
                .disabled(busy)
                .navigationTitle(waiting ? "Ko laukiama?" : "Koks rezultatas?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Atšaukti") { dismiss() }.disabled(busy)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Perkelti") {
                            if let answer { Task { await send(answer) } }
                        }
                        .disabled(busy || answer == nil || (!waiting && card.isCancelled))
                    }
                }
            }
            .interactiveDismissDisabled(busy)
            .presentationDetents([.medium, .large])
            .onAppear { typing = true }
        }

        private func send(_ fields: JSON) async {
            guard !busy else { return }
            problem = Board.problem(question.column, text, card)
            guard problem == nil else { return }
            busy = true
            defer { busy = false }
            switch await center.move(card, to: question.column, fields, model: model) {
            case .done: dismiss()
            case .failed(let why): problem = why
            case .stale(let now, let why):
                card = now
                // Its own words of the other place are not to be lost under these.
                let there = question.column == .waiting ? now.waitingOn : now.result
                problem = Board.problem(question.column, text, now) ?? there.map { "\(why). Ten parašyta: \($0)" } ?? why
            case .full(let refusal): problem = refusal.text
            }
        }
    }
}

/// The names of the columns with the number of cards: a tap goes there, a card dropped here moves there.
private struct ColumnStrip: View {
    let lanes: [BoardLane]
    @Binding var shown: BoardColumn?
    let takes: (BoardColumn) -> Bool
    let drop: ([String], BoardColumn) -> Bool

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(lanes) { lane in
                        Chip(lane: lane, chosen: lane.column == shown, takes: takes, drop: drop) {
                            withAnimation(.snappy) { shown = lane.column }
                        }
                        .id(lane.column)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .onChange(of: shown) { _, now in
                withAnimation(.snappy) { reader.scrollTo(now, anchor: .center) }
            }
        }
    }

    private struct Chip: View {
        let lane: BoardLane
        let chosen: Bool
        let takes: (BoardColumn) -> Bool
        let drop: ([String], BoardColumn) -> Bool
        let choose: () -> Void
        @State private var aimed = false

        var body: some View {
            Button(action: choose) {
                HStack(spacing: 5) {
                    Text(lane.column.title)
                    Text("\(lane.cards.count)").monospacedDigit().foregroundStyle(chosen ? .primary : .secondary)
                }
                .font(.subheadline.weight(chosen ? .semibold : .regular))
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background((aimed ? Theme.accent.opacity(0.45) : chosen ? Theme.accent.opacity(0.2) : Color.primary.opacity(0.06)), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .dropDestination(for: String.self) { tickets, _ in drop(tickets, lane.column) } isTargeted: { aimed = $0 && takes(lane.column) }
            .sensoryFeedback(.selection, trigger: aimed) { _, now in now }
            .accessibilityLabel("\(lane.column.title), kortelių: \(lane.cards.count)")
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }
}

private struct LaneView: View {
    let lane: BoardLane
    let queue: BoardQueue
    /// How many more of them the server has.
    let hidden: Int
    let hidesProject: Bool
    @Binding var shown: BoardColumn?
    let open: (BoardCard) -> Void
    let move: (BoardCard, BoardColumn) -> Void
    let lift: (BoardCard) -> Void
    let takes: (BoardColumn) -> Bool
    let drop: ([String], BoardColumn) -> Bool
    let refresh: () async -> Void
    @State private var aimed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(lane.column.title).font(.headline)
                Spacer()
                Text(hidden > 0 ? "\(lane.cards.count)+" : "\(lane.cards.count)").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(lane.column.title), kortelių: \(lane.cards.count)")
            .accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(lane.cards) { card in
                        CardView(card: card, column: lane.column, hidesProject: hidesProject, open: { open(card) }, move: { move(card, $0) }, lift: { lift(card) })
                    }
                    if lane.cards.isEmpty {
                        Text("Čia tuščia").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                    if hidden > 0 {
                        Text("Rodomos naujausios").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .refreshable { await refresh() }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.card.opacity(0.45), in: .rect(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2).opacity(aimed && takes(lane.column) ? 1 : 0)
        }
        .contentShape(.rect)
        .dropDestination(for: String.self) { tickets, _ in drop(tickets, lane.column) } isTargeted: { aimed = $0 }
        // A card held over the edge of a neighbour turns the board to it, also when it only passes by.
        .task(id: aimed) {
            guard aimed, shown != lane.column else { return }
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { withAnimation(.snappy) { shown = lane.column } }
        }
        .sensoryFeedback(.selection, trigger: aimed) { _, now in now && takes(lane.column) }
    }
}

private struct CardView: View {
    @Environment(TaskCenter.self) private var center
    @Environment(\.openURL) private var openURL
    let card: BoardCard
    let column: BoardColumn
    let hidesProject: Bool
    let open: () -> Void
    let move: (BoardColumn) -> Void
    let lift: () -> Void

    private var busy: Bool { center.moves.isBusy(card.id) }
    private var targets: [BoardColumn] { Board.targets(card, from: column, center.features) }

    private var urgency: (text: String, tint: Color)? {
        switch card.priority {
        case 1: return ("Skubu", .red)
        case 2: return ("Svarbu", .orange)
        case 4: return ("Neskubu", .secondary)
        default: return nil
        }
    }

    private var place: String? {
        let parts = [hidesProject ? nil : card.projectName,
                     card.json["area_name"].string.map { [card.json["area_emoji"].string, $0].compactMap { $0 }.joined(separator: " ") }]
        let text = parts.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    /// What is waited for matters only while it waits.
    private var waits: String? { column == .waiting ? card.waitingOn : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if card.number != nil || urgency != nil {
                HStack(spacing: 8) {
                    if let number = card.number { Text(number).foregroundStyle(.secondary).monospacedDigit() }
                    if let urgency { Text(urgency.text).foregroundStyle(urgency.tint) }
                }
                .font(.caption.weight(.semibold))
            }
            Text(card.title)
                .strikethrough(card.isCancelled)
                .foregroundStyle(card.isCancelled ? .secondary : .primary)
                .lineLimit(5)
            if let place {
                Group {
                    // The folder stands for a project; an area has a picture of its own.
                    if hidesProject || card.projectName == nil { Text(place) } else { Label(place, systemImage: "folder") }
                }
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            if let due = card.due, column != .done {
                Label("iki \(TaskItem.short(due))", systemImage: "flag").font(.footnote).foregroundStyle(card.overdue ? .red : .secondary)
            }
            if let waits {
                Label(waits, systemImage: "hourglass").font(.footnote).foregroundStyle(card.waitsOwner ? .orange : .secondary).lineLimit(3)
            }
            HStack {
                if let session = card.session {
                    Link(destination: session) { Label(card.sessionName ?? "Sesija", systemImage: "arrow.up.right.square").frame(minHeight: 44) }
                } else if let name = card.sessionName {
                    Label(name, systemImage: "terminal").foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if busy {
                    ProgressView().frame(minHeight: 44)
                } else {
                    Menu {
                        ForEach(targets) { target in Button(target.title) { move(target) } }
                    } label: {
                        Label("Perkelti", systemImage: "arrow.left.arrow.right").frame(minHeight: 44)
                    }
                }
            }
            .font(.footnote.weight(.medium))
            // The buttons are taller than their words: the words keep close to the rest.
            .padding(.top, -8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 2)
        .glassCard(18)
        .opacity(busy ? 0.6 : 1)
        .contentShape(.rect(cornerRadius: 18))
        .onTapGesture(perform: open)
        .onDrag {
            lift()
            return NSItemProvider(object: card.ticket as NSString)
        } preview: {
            Text(card.title).lineLimit(3).padding(14).frame(width: 240, alignment: .leading).background(Theme.card, in: .rect(cornerRadius: 18))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
        .accessibilityActions {
            if !busy { ForEach(targets) { target in Button("Perkelti: \(target.title)") { move(target) } } }
            if let session = card.session { Button("Atidaryti sesiją") { openURL(session) } }
        }
    }

    private var spoken: String {
        [card.number, card.title, urgency?.text, card.isCancelled ? "atšaukta" : nil, place, column == .done ? nil : card.due.map { "iki \(TaskItem.short($0))" },
         waits.map { "laukiama: \($0)" }, busy ? "perkeliama" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}
