import DashKit
import SwiftUI

/// The inbox, one card at a time: throw it right for today, left for someday, up for the next actions.
struct TriageScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(TaskCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    @State private var answer = Resource()
    @State private var sorted: Set<Int> = []
    @State private var offset = CGSize.zero
    @State private var count = 0

    private enum Move {
        case today, someday, next, done

        var title: String {
            switch self {
            case .today: return "Šiandien"
            case .someday: return "Kada nors"
            case .next: return "Kiti veiksmai"
            case .done: return "Atlikta"
            }
        }

        var symbol: String {
            switch self {
            case .today: return "sun.max.fill"
            case .someday: return "moon.zzz.fill"
            case .next: return "arrow.up.circle.fill"
            case .done: return "checkmark.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .today: return .orange
            case .someday: return .indigo
            case .next: return .blue
            case .done: return .green
            }
        }
    }

    private var items: [TaskItem] {
        answer.json["items"].array.compactMap(TaskItem.init).filter { !sorted.contains($0.id) }
    }

    /// Where the card would go if let go now.
    private var aim: Move? {
        if offset.width > 90 { return .today }
        if offset.width < -90 { return .someday }
        if offset.height < -90 { return .next }
        return nil
    }

    var body: some View {
        let items = items
        NavigationStack {
            VStack(spacing: 20) {
                if answer.json.isNull {
                    Freshness(resource: answer)
                    Spacer()
                } else if let top = items.first {
                    Text("Liko \(items.count)").font(.subheadline).foregroundStyle(.secondary).contentTransition(.numericText())
                    ZStack {
                        ForEach(Array(items.prefix(3).enumerated().reversed()), id: \.element.id) { index, item in
                            card(item)
                                .scaleEffect(index == 0 ? 1 : 1 - CGFloat(index) * 0.05)
                                .offset(y: CGFloat(index) * 14)
                                .offset(index == 0 ? offset : .zero)
                                .rotationEffect(.degrees(index == 0 ? Double(offset.width) / 18 : 0))
                                .overlay(alignment: .top) {
                                    if index == 0, let aim {
                                        Label(aim.title, systemImage: aim.symbol)
                                            .font(.headline)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(aim.tint, in: Capsule())
                                            .foregroundStyle(.white)
                                            .offset(offset)
                                            .padding(.top, 18)
                                    }
                                }
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .gesture(DragGesture()
                        .onChanged { offset = $0.translation }
                        .onEnded { _ in
                            if let aim { send(top, aim) } else { withAnimation(.spring) { offset = .zero } }
                        })
                    .sensoryFeedback(.impact, trigger: aim != nil)
                    HStack(spacing: 12) {
                        ForEach([Move.someday, .next, .done, .today], id: \.title) { move in
                            Button {
                                send(top, move)
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: move.symbol).font(.title2)
                                    Text(move.title).font(.caption2)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.bordered)
                            .tint(move.tint)
                        }
                    }
                } else {
                    Spacer()
                    Image(systemName: "tray").font(.system(size: 56)).foregroundStyle(.green).symbolEffect(.bounce, value: count)
                    Text("Gautieji tušti").font(.title2.weight(.semibold))
                    Text(count > 0 ? "Surūšiuota: \(count)" : "Nėra ką rūšiuoti").foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(20)
            .navigationTitle("Gautieji")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Baigti") { center.changed(); dismiss() } }
            }
            .task { await answer.load("/api/tasks", ["view": "inbox", "limit": "200"], model: model) }
        }
    }

    private func card(_ item: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.title).font(.title2.weight(.semibold))
            let details = item.details()
            if !details.isEmpty { Text(details).font(.subheadline).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
            if let age = item.json["age_days"].int, age > 0 {
                Label("Laukia \(age) d.", systemImage: "clock").font(.footnote).foregroundStyle(age > 3 ? Color.orange : Color.secondary)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: 320, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
    }

    private func send(_ item: TaskItem, _ move: Move) {
        let away: CGSize
        switch move {
        case .today: away = CGSize(width: 600, height: 0)
        case .someday: away = CGSize(width: -600, height: 0)
        case .next: away = CGSize(width: 0, height: -800)
        case .done: away = CGSize(width: 0, height: 800)
        }
        withAnimation(.easeIn(duration: 0.2)) { offset = away }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            sorted.insert(item.id)
            offset = .zero
            count += 1
            guard let api = model.api else { return }
            do {
                switch move {
                case .today: try await api.send("PATCH", "/api/tasks/\(item.id)", body: ["status": "todo", "when": "today"])
                case .someday: try await api.send("PATCH", "/api/tasks/\(item.id)", body: ["status": "someday"])
                case .next: try await api.send("PATCH", "/api/tasks/\(item.id)", body: ["status": "todo"])
                case .done: try await api.send("POST", "/api/tasks/complete", body: ["ids": [item.id]])
                }
            } catch {
                sorted.remove(item.id)
                count -= 1
                center.problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko išsaugoti"
            }
        }
    }
}
