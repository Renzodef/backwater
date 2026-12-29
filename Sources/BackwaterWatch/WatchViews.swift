import BackwaterGlance
import BackwaterKit
import SwiftUI
#if os(watchOS)
import WatchKit
#endif

private enum Look {
    static let accent = Color(red: 0.498, green: 0.839, blue: 0.769)
    static let soft = Color(red: 0.670, green: 0.645, blue: 0.600)
    static let row = Color(red: 0.120, green: 0.115, blue: 0.108)
    static let title = Font.system(.headline, design: .serif, weight: .regular)
}

private enum Page: Hashable {
    case phone
    case player
    case item(WatchItem)
    case add
}

public struct WatchRootView: View {
    let model: WatchModel
    @State private var path: [Page]
    @Environment(\.scenePhase) private var scenePhase

    public init(model: WatchModel) {
        self.model = model
        _path = State(initialValue: [])
    }

    public var body: some View {
        NavigationStack(path: $path) {
            WatchHome(model: model)
                .navigationTitle(Text(verbatim: "Backwater"))
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .phone: PhonePage(model: model)
                    case .player: PlayerPage(model: model)
                    case .item(let item): ItemPage(model: model, item: item) { path = [.player] }
                    case .add: AddPage(model: model)
                    }
                }
        }
        .tint(Look.accent)
        .task(id: scenePhase) {
            if scenePhase == .active { await model.opened() }
        }
    }
}

/// What plays on the iPhone, what plays here, and the music that is here.
public struct WatchHome: View {
    let model: WatchModel

    public init(model: WatchModel) { self.model = model }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if let song = model.player.current {
                    NavigationLink(value: Page.player) {
                        Row(title: song.title, detail: song.artist, symbol: model.player.isPlaying ? "waveform" : "play.fill") { WatchCover(model: model, id: song.coverArt) }
                    }
                }
                if model.isPhoneNear, let glance = model.phone?.glance {
                    NavigationLink(value: Page.phone) {
                        Row(title: glance.title, detail: String(localized: "On iPhone"), symbol: "iphone") { Picture(image: model.phoneCover) }
                    }
                }
                if model.account == nil {
                    Text("Open Backwater on your iPhone and sign in. This watch then finds your music by itself.")
                        .font(.footnote)
                        .foregroundStyle(Look.soft)
                        .padding(.vertical, 8)
                } else {
                    ForEach(model.music.items) { item in
                        NavigationLink(value: Page.item(item)) { ItemRow(model: model, item: item) }
                    }
                    NavigationLink(value: Page.add) {
                        Label("Add music", systemImage: "plus")
                            .font(.body)
                            .foregroundStyle(Look.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Look.row, in: .rect(cornerRadius: 14))
                    }
                    if model.music.items.isEmpty {
                        Text("Albums and playlists that you add play without your iPhone.")
                            .font(.footnote)
                            .foregroundStyle(Look.soft)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
        }
    }
}

// MARK: Music on the watch

public struct ItemPage: View {
    let model: WatchModel
    let item: WatchItem
    let opensPlayer: () -> Void

    @Environment(\.dismiss) private var dismiss

    public init(model: WatchModel, item: WatchItem, opensPlayer: @escaping () -> Void) {
        self.model = model
        self.item = item
        self.opensPlayer = opensPlayer
    }

    public var body: some View {
        let songs = model.music.songs(of: item)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    WatchCover(model: model, item: item)
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: item.title).font(Look.title).lineLimit(2)
                        ItemDetail(model: model, item: item)
                    }
                }
                HStack(spacing: 6) {
                    Button { play(songs) } label: { Wide(symbol: "play.fill") }
                        .accessibilityLabel("Play")
                    Button { play(songs, shuffled: true) } label: { Wide(symbol: "shuffle") }
                        .accessibilityLabel("Shuffle")
                }
                .disabled(songs.isEmpty)
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    Button { play(songs, startAt: index) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: song.title).lineLimit(1).foregroundStyle(song.id == model.player.current?.id ? Look.accent : .white)
                            if let artist = song.artist, artist != item.artist {
                                Text(verbatim: artist).font(.caption2).foregroundStyle(Look.soft).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                        .contentShape(.rect)
                    }
                }
                Button(role: .destructive) {
                    model.remove(item)
                    dismiss()
                } label: {
                    Text("Remove from this watch")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
        }
    }

    private func play(_ songs: [Song], startAt index: Int = 0, shuffled: Bool = false) {
        model.player.play(songs, startAt: index, shuffled: shuffled)
        opensPlayer()
    }
}

/// Playlists, then the newest albums, and a search for all the others. A tap brings them here or lets them go.
public struct AddPage: View {
    let model: WatchModel
    @State private var text = ""
    @State private var found: [WatchItem]?
    @State private var isLoading = false

    public init(model: WatchModel) { self.model = model }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                TextField("Search albums", text: $text)
                if let found {
                    ForEach(found) { AddRow(model: model, item: $0) }
                    if found.isEmpty { note("Nothing found.") }
                } else {
                    ForEach(model.playlists) { AddRow(model: model, item: $0) }
                    if !model.albums.isEmpty {
                        Text("Recently added").font(.footnote).foregroundStyle(Look.soft).padding(.top, 6)
                    }
                    ForEach(model.albums) { AddRow(model: model, item: $0) }
                    if model.isServerAway { note("Your server does not answer.") }
                }
                if isLoading { ProgressView().frame(maxWidth: .infinity) }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
        }
        .task {
            isLoading = model.playlists.isEmpty && model.albums.isEmpty
            await model.loadChoices()
            isLoading = false
        }
        .task(id: text) {
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                found = nil
                return
            }
            isLoading = true
            let result = await model.search(text)
            guard !Task.isCancelled else { return }
            found = result
            isLoading = false
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.footnote).foregroundStyle(Look.soft)
    }
}

private struct AddRow: View {
    let model: WatchModel
    let item: WatchItem
    @State private var isAsking = false
    @State private var failed = false
    @State private var shortage: SpaceShortage?

    var body: some View {
        let isHere = model.music.contains(item)
        Button {
            if isHere { return model.remove(item) }
            isAsking = true
            Task {
                failed = !(await model.keep(item) { shortage = $0 })
                isAsking = false
            }
        } label: {
            Row(title: item.title, detail: failed ? String(localized: "Your server does not answer.") : item.artist, symbol: isHere ? "checkmark.circle.fill" : "arrow.down.circle", isBusy: isAsking) {
                WatchCover(model: model, item: item)
            }
        }
        .disabled(isAsking)
        .accessibilityHint(isHere ? Text("Removes it from this watch") : Text("Downloads it to this watch"))
        .alert("Not enough space", isPresented: Binding { shortage != nil } set: { if !$0 { shortage = nil } }, presenting: shortage) { _ in
            Button("Download anyway") { Task { failed = !(await model.keep(item)) } }
            Button("Cancel", role: .cancel) {}
        } message: { shortage in
            Text(verbatim: shortage.text)
        }
    }
}

private struct ItemRow: View {
    let model: WatchModel
    let item: WatchItem

    var body: some View {
        HStack(spacing: 8) {
            WatchCover(model: model, item: item).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: item.title).lineLimit(2)
                ItemDetail(model: model, item: item)
            }
            Spacer(minLength: 0)
        }
        .rowBackground()
    }
}

/// The artist, or how far the download is.
private struct ItemDetail: View {
    let model: WatchModel
    let item: WatchItem

    var body: some View {
        let progress = model.music.progress(of: item)
        Group {
            if progress.ready < progress.all, model.music.isFull {
                Text("Not enough space").foregroundStyle(Look.accent)
            } else if progress.ready < progress.all {
                Text("\(progress.ready) of \(progress.all)").foregroundStyle(Look.accent).monospacedDigit()
            } else if let artist = item.artist {
                Text(verbatim: artist).foregroundStyle(Look.soft)
            } else {
                Text("\(progress.all) songs").foregroundStyle(Look.soft)
            }
        }
        .font(.caption2)
        .lineLimit(1)
    }
}

private struct Row<Cover: View>: View {
    let title: String
    let detail: String?
    let symbol: String
    var isBusy = false
    @ViewBuilder let cover: Cover

    var body: some View {
        HStack(spacing: 8) {
            cover.frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title).lineLimit(2)
                if let detail { Text(verbatim: detail).font(.caption2).foregroundStyle(Look.soft).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if isBusy {
                ProgressView().frame(width: 20, height: 20)
            } else {
                Image(systemName: symbol).font(.footnote).foregroundStyle(Look.accent)
            }
        }
        .rowBackground()
    }
}

private extension View {
    func rowBackground() -> some View {
        padding(6)
            .padding(.trailing, 4)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Look.row, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
    }
}

private struct Wide: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(Look.accent)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(Look.row, in: .capsule)
    }
}

// MARK: Covers

private struct Picture: View {
    let image: CGImage?
    var symbol = "music.note"

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color(red: 0.063, green: 0.369, blue: 0.333)
                        Image(systemName: symbol).foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 6))
    }
}

private struct WatchCover: View {
    let model: WatchModel
    let id: String?
    let symbol: String
    @State private var image: CGImage?

    init(model: WatchModel, id: String?, symbol: String = "music.note") {
        self.model = model
        self.id = id
        self.symbol = symbol
    }

    init(model: WatchModel, item: WatchItem) {
        self.init(model: model, id: item.coverArt, symbol: item.isFavorites ? "heart.fill" : "music.note")
    }

    var body: some View {
        Picture(image: image, symbol: symbol)
            .task(id: id) { image = await model.cover(id) }
    }
}

// MARK: Players

/// Controls what plays on the iPhone.
public struct PhonePage: View {
    let model: WatchModel

    public init(model: WatchModel) { self.model = model }

    public var body: some View {
        let glance = model.phone?.glance
        PlayerFace(title: glance?.title ?? "", artist: glance?.artist, isPlaying: glance?.isPlaying ?? false, image: model.phoneCover, isOnPhone: true) { action in
            Task { await model.perform(action) }
        }
    }
}

/// Controls what plays on the watch.
public struct PlayerPage: View {
    let model: WatchModel
    @State private var image: CGImage?

    public init(model: WatchModel) { self.model = model }

    public var body: some View {
        let song = model.player.current
        PlayerFace(title: song?.title ?? "", artist: song?.artist, isPlaying: model.player.isPlaying, image: image, isOnPhone: false) { action in
            switch action {
            case .toggle: model.player.toggle()
            case .next: model.player.next()
            case .previous: model.player.previous()
            }
        }
        .overlay(alignment: .top) {
            if model.player.couldNotStart {
                Text("Connect headphones to listen.")
                    .font(.footnote)
                    .padding(8)
                    .background(.black.opacity(0.7), in: .capsule)
            }
        }
        .task(id: song?.coverArt) { image = await model.cover(song?.coverArt) }
    }
}

/// The whole cover, with the words and the buttons on its darkened foot.
private struct PlayerFace: View {
    let title: String
    let artist: String?
    let isPlaying: Bool
    let image: CGImage?
    let isOnPhone: Bool
    let perform: (PlaybackAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Spacer(minLength: 0)
            Text(verbatim: title).font(Look.title).lineLimit(1)
            Text(verbatim: artist ?? "").font(.caption2).opacity(0.75).lineLimit(1)
            HStack {
                button("backward.fill", "Previous", .previous)
                Spacer(minLength: 0)
                Button { perform(.toggle) } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.black)
                        .frame(width: 50, height: 50)
                        .background(Look.accent, in: .circle)
                }
                .accessibilityLabel(isPlaying ? Text("Pause") : Text("Play"))
                Spacer(minLength: 0)
                button("forward.fill", "Next", .next)
            }
            .padding(.top, 6)
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .trailing) { Volume(isOnPhone: isOnPhone) }
        .background {
            Picture(image: image)
                .overlay { LinearGradient(stops: [.init(color: .black.opacity(0.15), location: 0.2), .init(color: .black.opacity(0.88), location: 0.75)], startPoint: .top, endPoint: .bottom) }
                .ignoresSafeArea()
        }
        .toolbarBackground(.hidden, for: .automatic)
    }

    private func button(_ symbol: String, _ label: LocalizedStringKey, _ action: PlaybackAction) -> some View {
        Button { perform(action) } label: {
            Image(systemName: symbol).font(.body).frame(width: 44, height: 44).contentShape(.circle)
        }
        .accessibilityLabel(label)
    }
}

#if os(watchOS)
/// The Digital Crown turns the volume, of the iPhone or of the watch.
private struct Volume: View {
    let isOnPhone: Bool

    var body: some View {
        Control(origin: isOnPhone ? .companion : .local).frame(width: 12, height: 44)
    }

    private struct Control: WKInterfaceObjectRepresentable {
        let origin: WKInterfaceVolumeControl.Origin

        func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl {
            let control = WKInterfaceVolumeControl(origin: origin)
            control.focus()
            return control
        }

        func updateWKInterfaceObject(_ control: WKInterfaceVolumeControl, context: Context) {}
    }
}
#else
private struct Volume: View {
    let isOnPhone: Bool
    var body: some View { EmptyView() }
}
#endif
