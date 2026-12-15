import AVKit
import DashKit
import SwiftUI

/// A picture or a video of the diary, wherever it lives on the server.
enum MediaRef: Identifiable, Hashable {
    /// A file of the diary itself, by its id.
    case saved(String)
    /// A photo in the copy of the phone, by its path there.
    case phone(String)
    /// A video in the copy of the phone.
    case video(String, length: String?)

    var id: String {
        switch self {
        case .saved(let id): return "m:" + id
        case .phone(let ref): return "p:" + ref
        case .video(let ref, _): return "v:" + ref
        }
    }

    /// Back from `id`, for the pictures an entry can hold.
    init?(id: String) {
        let name = String(id.dropFirst(2))
        switch id.prefix(2) {
        case "m:": self = .saved(name)
        case "p:": self = .phone(name)
        default: return nil
        }
    }

    var path: String {
        switch self {
        case .saved(let id): return "/api/diary/media/\(id)"
        case .phone(let ref), .video(let ref, _): return "/api/diary/phone/\(ref)"
        }
    }

    var isVideo: Bool {
        if case .video = self { return true }
        return false
    }
}

/// A square tile of a picture or a video.
struct MediaTile: View {
    let item: MediaRef

    var body: some View {
        switch item {
        case .video(_, let length):
            ZStack {
                LinearGradient(colors: [.teal.opacity(0.75), .indigo.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 4) {
                    Image(systemName: "play.fill").font(.title2)
                    if let length { Text(length).font(.caption2).monospacedDigit() }
                }
                .foregroundStyle(.white)
            }
        default:
            RemoteImage(path: item.path, query: ["s": "t"])
        }
    }
}

/// What the viewer is asked to show.
struct ViewerSeed: Identifiable {
    let id = UUID()
    let items: [MediaRef]
    let start: Int
}

/// Pictures and videos full screen, one swipe apart.
struct MediaViewer: View {
    @Environment(\.dismiss) private var dismiss
    let seed: ViewerSeed
    @State private var index: Int

    init(seed: ViewerSeed) {
        self.seed = seed
        _index = State(initialValue: seed.start)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(Array(seed.items.enumerated()), id: \.offset) { offset, item in
                    Group {
                        if item.isVideo {
                            VideoPage(path: item.path, active: index == offset)
                        } else {
                            ZoomPage(path: item.path)
                        }
                    }
                    .tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(.black)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("\(index + 1) / \(seed.items.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Uždaryti", systemImage: "xmark") { dismiss() } }
            }
        }
    }
}

private struct ZoomPage: View {
    @Environment(AppModel.self) private var model
    let path: String
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(MagnifyGesture()
                        .onChanged { scale = min(max(base * $0.magnification, 1), 5) }
                        .onEnded { _ in base = scale })
                    .onTapGesture(count: 2) {
                        withAnimation(.snappy) {
                            scale = scale > 1 ? 1 : 2.5
                            base = scale
                        }
                    }
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { image = await ImageStore.image(path, ["s": "m"], api: model.api) }
    }
}

private struct VideoPage: View {
    @Environment(AppModel.self) private var model
    let path: String
    let active: Bool
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else {
                ProgressView().tint(.white)
            }
        }
        .onAppear {
            guard player == nil, let file = model.api?.signed(path) else { return }
            // The server wants the sign-in on every request of the stream as well.
            let asset = AVURLAsset(url: file.url, options: ["AVURLAssetHTTPHeaderFieldsKey": file.headers])
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        }
        .onChange(of: active) { _, now in
            if now { player?.play() } else { player?.pause() }
        }
        .onDisappear { player?.pause() }
    }
}

/// A grid of tiles; a tap opens the viewer or, while choosing, ticks the tile.
struct MediaBoard: View {
    let items: [MediaRef]
    var choosing = false
    @Binding var chosen: Set<String>
    let open: (Int) -> Void

    private let columns = [GridItem(.adaptive(minimum: 92, maximum: 140), spacing: 3)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                MediaTile(item: item)
                    .aspectRatio(1, contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if choosing && !item.isVideo {
                            Image(systemName: chosen.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(.white, chosen.contains(item.id) ? Theme.accent : Color.black.opacity(0.25))
                                .padding(5)
                        }
                    }
                    .opacity(choosing && item.isVideo ? 0.4 : 1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !choosing {
                            open(index)
                        } else if !item.isVideo {
                            if chosen.contains(item.id) { chosen.remove(item.id) } else { chosen.insert(item.id) }
                        }
                    }
                    .accessibilityLabel(item.isVideo ? "Vaizdo įrašas" : "Nuotrauka")
            }
        }
    }
}
