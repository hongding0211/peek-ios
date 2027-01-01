import SwiftUI

// Preserve capture order in the viewer. Only the grid distributes items by height.
enum Waterfall {
    static let gap: CGFloat = 9
    static let inset: CGFloat = 12
    static let captionHeight: CGFloat = 38

    static func columns(for width: CGFloat) -> Int { width >= 600 ? 3 : 2 }

    static func distribute(_ aspects: [CGFloat], width: CGFloat, offsets: [CGFloat]) -> [[Int]] {
        let count = offsets.count
        guard count > 0 else { return [] }
        var indices = Array(repeating: [Int](), count: count)
        var heights = offsets
        for (index, aspect) in aspects.enumerated() {
            let column = heights.indices.min(by: { heights[$0] < heights[$1] }) ?? 0
            indices[column].append(index)
            heights[column] += width / aspect + captionHeight + gap
        }
        return indices
    }
}

struct GalleryEntry: Identifiable {
    let record: ScanRecord
    let thumbnail: UIImage?
    let aspect: CGFloat
    var id: Int64 { record.id }
    var title: String { "\(record.car.make) \(record.car.model)" }

    init(_ record: ScanRecord) {
        self.record = record
        let image = UIImage(data: record.thumbnail)
        thumbnail = image
        if let size = image?.size, size.height > 0 {
            aspect = min(2.65, max(0.55, size.width / size.height))
        } else {
            aspect = 1
        }
    }
}

@MainActor @Observable final class Gallery {
    private(set) var items = [GalleryEntry]()
    private(set) var next: Int64?
    private(set) var loaded = false
    private(set) var loading = false
    private(set) var failure: ScanProblem?
    private let samples: [ScanRecord]?
    private let photos = NSCache<NSNumber, UIImage>()

    init(samples: [ScanRecord]?) {
        self.samples = samples
        photos.countLimit = 6
    }

    var needsLogin: Bool { failure == .login || failure == .forbidden || failure == .keychain }

    func clear() {
        photos.removeAllObjects()
        items = []
        next = nil
        loaded = false
        failure = nil
    }

    func report(_ problem: ScanProblem) {
        if [.login, .forbidden, .keychain].contains(problem) { clear() }
        failure = problem
    }

    func load(before: Int64? = nil) async {
        guard !loading, before == nil || before == next else { return }
        loading = true
        defer { loading = false }
        failure = nil
        do {
            let page: HistoryPage
            if let samples {
                page = HistoryPage(items: samples, next: nil)
            } else {
                page = try await ScanAPI.history(before: before)
            }
            try Task.checkCancellation()
            let batch = page.items.map(GalleryEntry.init)
            if before != nil {
                guard before == next else { return }
                items.append(contentsOf: batch)
            } else {
                items = batch
            }
            next = page.next
            loaded = true
        } catch {
            if !Task.isCancelled { report(error as? ScanProblem ?? .unavailable) }
        }
    }

    func photo(for item: GalleryEntry) async throws -> UIImage? {
        if samples != nil { return item.thumbnail }
        let key = NSNumber(value: item.id)
        if let cached = photos.object(forKey: key) { return cached }
        let data = try await ScanAPI.photo(id: item.id)
        try Task.checkCancellation()
        guard let image = UIImage(data: data) else { throw ScanProblem.image }
        let ready = await image.byPreparingForDisplay() ?? image
        try Task.checkCancellation()
        photos.setObject(ready, forKey: key)
        return ready
    }
}

struct HistoryView: View {
    private let usesServer: Bool
    @State private var gallery: Gallery
    @State private var opened: GalleryEntry?
    @State private var signingIn = false
    @State private var revision = 0
    @State private var nearEnd = false

    init(samples: [ScanRecord]?) {
        usesServer = samples == nil
        _gallery = State(initialValue: Gallery(samples: samples))
    }

    var body: some View {
        Group {
            if !gallery.items.isEmpty {
                grid
            } else if let failure = gallery.failure {
                ContentUnavailableView {
                    Text(LocalizedStringKey(failure == .login ? "连接后查看记录" : failure.message))
                } actions: {
                    Button(LocalizedStringKey(gallery.needsLogin ? "连接" : "重试")) {
                        if gallery.needsLogin { signingIn = true }
                        else { revision += 1 }
                    }
                    .buttonStyle(.bordered)
                }
            } else if gallery.loaded {
                ContentUnavailableView("还没有扫描记录", systemImage: "photo.on.rectangle")
            } else {
                ProgressView().tint(.gray)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            if usesServer, gallery.loaded || gallery.failure == .unavailable {
                HStack {
                    Spacer()
                    Button { signingIn = true } label: {
                        Image(systemName: "server.rack").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("连接服务器")
                    .disabled(gallery.loading)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
        }
        .tint(.white)
        .presentationBackground(Ink.night)
        .statusBarHidden()
        .task(id: revision) {
            if !gallery.loaded { await gallery.load() }
        }
        .onChange(of: gallery.failure) { _, problem in
            if gallery.needsLogin {
                if opened != nil { opened = nil }
                else if problem == .login { signingIn = true }
            }
        }
        .fullScreenCover(item: $opened, onDismiss: {
            if gallery.failure == .login { signingIn = true }
        }) { item in
            PhotoViewer(gallery: gallery, initial: item.id)
        }
        .sheet(isPresented: $signingIn) {
            SignIn {
                gallery.clear()
                signingIn = false
                revision += 1
            }
        }
    }

    private var grid: some View {
        GeometryReader { safe in
            waterfall(insets: safe.safeAreaInsets)
                .ignoresSafeArea(.container, edges: .horizontal)
        }
        .padding(.top, 24)
    }

    private func waterfall(insets: EdgeInsets) -> some View {
        GeometryReader { proxy in
            let count = Waterfall.columns(for: proxy.size.width)
            let available = proxy.size.width - 2 * Waterfall.inset - CGFloat(count - 1) * Waterfall.gap
            let width = max(1, available / CGFloat(count))
            let items = gallery.items
            // A corner camera only needs clearance above the outermost column.
            let offsets = (0..<count).map { column in
                max(0, (column == 0 ? insets.leading : column == count - 1 ? insets.trailing : 0) - 20)
            }
            let columns = Waterfall.distribute(items.map(\.aspect), width: width, offsets: offsets)
            ScrollView {
                HStack(alignment: .top, spacing: Waterfall.gap) {
                    ForEach(columns.indices, id: \.self) { column in
                        LazyVStack(spacing: Waterfall.gap) {
                            ForEach(columns[column], id: \.self) { i in
                                let item = items[i]
                                Button {
                                    opened = item
                                } label: {
                                    GalleryCard(item: item, width: width)
                                }
                                .buttonStyle(Press())
                                .accessibilityLabel(Text(verbatim: item.title))
                                .accessibilitySortPriority(Double(items.count - i))
                            }
                        }
                        .frame(width: width)
                        .padding(.top, offsets[column])
                    }
                }
                .frame(maxWidth: .infinity)
                if let next = gallery.next {
                    if gallery.failure != nil {
                        Button("重试") { Task { await gallery.load(before: next) } }
                            .frame(height: 44)
                    } else {
                        ProgressView().tint(.gray)
                            .frame(height: 44)
                    }
                }
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { scroll in
                scroll.visibleRect.maxY >= scroll.contentSize.height - 240
            } action: { _, approaching in nearEnd = approaching }
            .task(id: nearEnd ? gallery.next : nil) {
                if nearEnd, let next = gallery.next { await gallery.load(before: next) }
            }
            .refreshable { await gallery.load() }
            .accessibilityLabel("扫描记录")
        }
    }
}

struct GalleryCard: View {
    let item: GalleryEntry
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let thumbnail = item.thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else {
                    Color(white: 0.14).overlay { Image(systemName: "photo") }
                }
            }
            .frame(width: width, height: width / item.aspect)
            .clipped()
            Text(verbatim: item.title)
                .font(.custom("BarlowCondensed-Bold", fixedSize: 17))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 10)
                .frame(width: width, height: Waterfall.captionHeight, alignment: .leading)
        }
        .background(Color(white: 0.12))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
    }
}
