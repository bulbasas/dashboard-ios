import DashKit
import SwiftUI

enum Theme {
    static let amber = Color(red: 0.95, green: 0.65, blue: 0.25)
    static let accent = Color(red: 0.91, green: 0.40, blue: 0.35)
    static let gradient = LinearGradient(colors: [amber, accent], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let page = Color(.systemGroupedBackground)
    static let card = Color(.secondarySystemGroupedBackground)

    static func band(_ score: Int?) -> Color {
        guard let score else { return .secondary }
        switch RecoveryBand(score: score) {
        case .great: return .green
        case .good: return .mint
        case .medium: return .orange
        case .low: return .red
        }
    }

    /// The colour names the server gives to the items of a day.
    static func tone(_ name: String?) -> Color {
        switch name {
        case "orange": return .orange
        case "violet": return .purple
        case "rose": return .pink
        case "amber": return amber
        case "blue": return .blue
        case "teal": return .teal
        case "slate": return .gray
        case "green": return .green
        default: return accent
        }
    }

    /// The icon names the server gives to the items of a day.
    static func symbol(_ name: String?) -> String {
        switch name {
        case "task": return "checkmark.circle"
        case "time": return "timer"
        case "food": return "fork.knife"
        case "cal": return "calendar"
        case "photo": return "photo"
        case "video": return "video"
        case "screen": return "iphone"
        case "heart": return "heart"
        case "pill": return "pills"
        case "mind": return "brain.head.profile"
        case "run": return "figure.run"
        case "walk", "hike": return "figure.walk"
        case "ride", "bike": return "figure.outdoor.cycle"
        case "swim": return "figure.pool.swim"
        case "ski": return "figure.skiing.downhill"
        case "gym", "strength": return "dumbbell"
        default: return "circle.dotted"
        }
    }
}

/// A block of a screen, on glass.
struct Card<Content: View>: View {
    private let title: String?
    private let symbol: String?
    private let tint: Color
    private let content: Content

    init(title: String? = nil, symbol: String? = nil, tint: Color = .secondary, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack(spacing: 6) {
                    if let symbol { Image(systemName: symbol).foregroundStyle(tint) }
                    Text(title).foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.semibold))
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard(22)
    }
}

/// A number with its name: half of a row.
struct Tile: View {
    let title: String
    let value: String
    var unit: String = ""
    var note: String = ""
    var symbol: String = "circle"
    var tint: Color = Theme.accent

    var body: some View {
        Card(title: title, symbol: symbol, tint: tint) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.title2.weight(.semibold)).monospacedDigit()
                if !unit.isEmpty { Text(unit).font(.subheadline).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            if !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Says how old the shown data is, and when the server could not be reached.
struct Freshness: View {
    let resource: Resource

    var body: some View {
        if let problem = resource.problem {
            Label(text(problem), systemImage: "wifi.slash")
                .font(.footnote)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if resource.json.isNull && resource.loading {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        }
    }

    private func text(_ problem: String) -> String {
        guard let updated = resource.updated else { return problem }
        return "\(problem). Rodoma \(updated.formatted(date: .abbreviated, time: .shortened)) kopija"
    }
}

/// The bar at the bottom with what was just done and the way back.
struct NoticeBar: View {
    let text: String
    var symbol = "checkmark.circle.fill"
    var tint = Color.green
    /// The name of the button; none without a way back.
    var action: String?
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.subheadline).lineLimit(1)
            Spacer(minLength: 0)
            if let action {
                Button(action, action: perform).font(.subheadline.weight(.semibold))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// A picture that needs the sign-in.
struct RemoteImage: View {
    @Environment(AppModel.self) private var model
    let path: String
    var query: [String: String] = [:]
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: path) {
                image = await ImageStore.image(path, query, api: model.api)
            }
    }
}

/// A ring with a score of 0...100 inside.
struct ScoreRing: View {
    let score: Int?
    var size: CGFloat = 96

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: size * 0.1)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(score ?? 0, 0), 100)) / 100)
                .stroke(Theme.band(score), style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(score.map(String.init) ?? "–")
                .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: size, height: size)
        .accessibilityLabel(score.map { "\($0) iš 100" } ?? "nėra duomenų")
    }
}

extension View {
    /// The question before typed text is thrown away; `keep` is there when it can wait as a draft.
    func askToDiscard(_ asking: Binding<Bool>, message: String = "Tai, kas parašyta, dar neišsaugota.", keep: (@MainActor () -> Void)? = nil, discard: @escaping @MainActor () -> Void) -> some View {
        alert("Išmesti pakeitimus?", isPresented: asking) {
            Button("Išmesti", role: .destructive, action: discard)
            if let keep { Button("Palikti juodraštį", action: keep) }
            Button("Tęsti", role: .cancel) {}
        } message: {
            Text(message)
        }
    }

    /// The look of every scrolling screen.
    func page() -> some View {
        self.scrollContentBackground(.hidden).background(Backdrop().ignoresSafeArea())
    }

    /// The surface of every block: Liquid Glass over the backdrop, the same in the light and the dark look.
    func glassCard(_ radius: CGFloat = 24, interactive: Bool = false) -> some View {
        self.glassEffect(interactive ? .regular.interactive() : .regular, in: .rect(cornerRadius: radius, style: .continuous))
    }
}

/// The colour behind every screen: a warm glow at the top that fades into the page, so the glass has something to bend.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Theme.page
            LinearGradient(colors: [Theme.amber.opacity(scheme == .dark ? 0.30 : 0.38), Theme.accent.opacity(scheme == .dark ? 0.10 : 0.16), .clear],
                           startPoint: .top, endPoint: .center)
            RadialGradient(colors: [Dark.violet.opacity(scheme == .dark ? 0.16 : 0.14), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 520)
        }
    }
}

/// Which look the owner chose: the one of the iPhone, light or dark.
enum Look: String, CaseIterable, Identifiable {
    case system, light, dark
    static let key = "look"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .system: "Kaip iPhone"
        case .light: "Šviesi"
        case .dark: "Tamsi"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
