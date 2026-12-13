import DashKit
import SwiftUI

/// The months as calendars with the photo of the day in every cell.
/// A pinch or the two buttons change how many months fit across: one, two or three.
struct PhotoCalendarScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var day: String
    @AppStorage("diary.calendar.across") private var across = 1
    @State private var count = 12
    /// The oldest month the phone has photos of; nil until the server says.
    @State private var first: String?

    private var months: [String] {
        var out: [String] = []
        var month = String(Day.today().prefix(7))
        for _ in 0..<count {
            out.append(month)
            if let first, month <= first { break }
            month = Self.previous(month)
        }
        return out
    }

    var body: some View {
        let months = months
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: across), spacing: across == 1 ? 24 : 16) {
                    ForEach(months, id: \.self) { month in
                        MonthBlock(month: month, chosen: day, across: across) { picked in
                            day = picked
                            dismiss()
                        } open: {
                            withAnimation(.snappy) { across = 1 }
                            Task {
                                try? await Task.sleep(for: .milliseconds(250))
                                withAnimation { proxy.scrollTo(month, anchor: .top) }
                            }
                        } found: { oldest in
                            if first == nil { first = oldest }
                        }
                        .id(month)
                        .onAppear {
                            if month == months.last, count < 600, first.map({ month > $0 }) ?? true { count += 12 }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
            }
        }
        .simultaneousGesture(MagnifyGesture().onEnded { value in
            if value.magnification > 1.2 { zoom(-1) } else if value.magnification < 0.83 { zoom(1) }
        })
        .page()
        .navigationTitle("Kalendorius")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Mažinti", systemImage: "minus.magnifyingglass") { zoom(1) }.disabled(across >= 3)
                Button("Didinti", systemImage: "plus.magnifyingglass") { zoom(-1) }.disabled(across <= 1)
            }
        }
    }

    private func zoom(_ step: Int) {
        withAnimation(.snappy) { across = min(max(across + step, 1), 3) }
    }

    private static func previous(_ month: String) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return month }
        return parts[1] == 1 ? String(format: "%04d-12", parts[0] - 1) : String(format: "%04d-%02d", parts[0], parts[1] - 1)
    }
}

/// One month: the photo of the day in its cell, the number on top, a dot where an entry is written.
private struct MonthBlock: View {
    @Environment(AppModel.self) private var model
    let month: String
    let chosen: String
    let across: Int
    let pick: (String) -> Void
    let open: () -> Void
    let found: (String) -> Void
    @State private var photos = Resource()
    @State private var entries = Resource()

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
        let large = across == 1
        let today = Day.today()
        let shots = Dictionary(photos.json["days"].array.compactMap { item -> (String, String)? in
            guard let date = item["date"].string, let photo = item["photos"][0].string else { return nil }
            return (date, photo)
        }, uniquingKeysWith: { a, _ in a })
        let written = entries.json["days"]
        let gap: CGFloat = large ? 3 : 1.5
        VStack(alignment: .leading, spacing: large ? 8 : 4) {
            Text(Day.date(month + "-01")?.formatted(.dateTime.month(large ? .wide : .abbreviated).year().locale(Locale(identifier: "lt_LT"))).capitalized ?? month)
                .font(large ? .title3.weight(.bold) : .caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: 7), spacing: gap) {
                if large {
                    ForEach(["P", "A", "T", "K", "Pn", "Š", "S"], id: \.self) { Text($0).font(.caption2).foregroundStyle(.secondary) }
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                    if let cell {
                        let info = written[cell]
                        DayCell(day: cell, photo: shots[cell], large: large,
                                dot: (info["n"].int ?? 0) > 0 ? (info["mood"].int.map { Self.moods[min(max($0, 1), 5) - 1] } ?? Theme.accent) : nil,
                                today: cell == today, chosen: cell == chosen)
                            .opacity(cell > today ? 0.35 : 1)
                            .onTapGesture { if large, cell <= today { pick(cell) } }
                    } else {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if !large { open() } }
        .task(id: month) {
            async let a: Void = photos.load("/api/diary/photo-days", ["m": month], model: model)
            async let b: Void = entries.load("/api/diary/month", ["m": month], model: model)
            _ = await (a, b)
            if let oldest = photos.json["first"].string { found(String(oldest.prefix(7))) }
        }
    }
}

private struct DayCell: View {
    let day: String
    let photo: String?
    let large: Bool
    let dot: Color?
    let today: Bool
    let chosen: Bool

    var body: some View {
        let corner: CGFloat = large ? 9 : 3
        ZStack {
            if let photo {
                RemoteImage(path: "/api/diary/phone/\(photo)", query: ["s": "t"])
            } else {
                Rectangle().fill(.primary.opacity(0.06))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .overlay(alignment: .topLeading) {
            if large {
                Text(String(Int(day.suffix(2)) ?? 0))
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(photo == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                    .shadow(color: .black.opacity(photo == nil ? 0 : 0.7), radius: 2, y: 1)
                    .padding(4)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let dot, large {
                Circle().fill(dot).frame(width: 7, height: 7).overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1)).padding(4)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay {
            if chosen || today {
                RoundedRectangle(cornerRadius: corner, style: .continuous).stroke(Theme.accent, lineWidth: chosen ? 2.5 : 1.2)
            }
        }
        .contentShape(Rectangle())
        .accessibilityLabel(day)
    }
}
