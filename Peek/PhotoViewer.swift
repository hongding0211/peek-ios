import SwiftUI

struct PhotoViewer: View {
    let gallery: Gallery
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var current: Int64?
    @State private var showControls = false

    init(gallery: Gallery, initial: Int64) {
        self.gallery = gallery
        _current = State(initialValue: initial)
    }

    private var cursor: Int64? {
        gallery.items.suffix(3).contains(where: { $0.id == current }) ? gallery.next : nil
    }

    var body: some View {
        GeometryReader { outer in
            let safe = outer.safeAreaInsets
            GeometryReader { canvas in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(gallery.items) { item in
                            PhotoPage(gallery: gallery, item: item, safe: safe, active: current == item.id)
                                .frame(width: canvas.size.width, height: canvas.size.height)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(reduce ? nil : .easeInOut(duration: 0.18)) {
                                        showControls.toggle()
                                    }
                                }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.all, 0, for: .scrollContent)
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $current, anchor: .center)
                .overlay(alignment: .top) {
                    if showControls, let entry = gallery.items.first(where: { $0.id == current }) {
                        header(entry.record.date, safe: safe)
                            .transition(.opacity)
                    }
                }
            }
            .ignoresSafeArea()
            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                let delta = value.translation
                if delta.height > 78, delta.height > abs(delta.width) * 1.35 { dismiss() }
            })
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .accessibilityAction(.escape) { dismiss() }
        .task(id: cursor) {
            if let cursor { await gallery.load(before: cursor) }
        }
    }

    private func header(_ date: Date, safe: EdgeInsets) -> some View {
        ZStack {
            VStack(spacing: 2) {
                Text(date, format: .dateTime.year().month().day())
                    .font(.subheadline.weight(.semibold))
                Text(date, style: .time)
                    .font(.footnote).monospacedDigit()
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, max(64, safe.leading, safe.trailing))
            .shadow(color: .black, radius: 4)
            HStack {
                Button { dismiss() } label: { RoundGlyph(name: "xmark", diameter: 44) }
                    .buttonStyle(Press())
                    .accessibilityLabel("关闭")
                Spacer()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, max(14, safe.top + 6))
        .padding(.bottom, 32)
        .background(LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom))
    }
}

private struct PhotoPage: View {
    let gallery: Gallery
    let item: GalleryEntry
    let safe: EdgeInsets
    let active: Bool
    @State private var photo: UIImage?
    @State private var retry = 0
    @State private var failed = false
    @State private var infoHeight: CGFloat = 266

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let bottom = max(20, safe.bottom + 7)
            let width = max(1, min(320, size.width * 0.77))
            let scale = max(0.65, min(1, (size.height - bottom) / 680, width / 286))
            ZStack(alignment: .bottomTrailing) {
                Color.black
                if let image = photo ?? item.thumbnail {
                    picture(image, size: size, center: (size.height - bottom - infoHeight * scale) / 2 + 22)
                        .accessibilityHidden(true)
                }
                LinearGradient(colors: [.clear, .black.opacity(0.50)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .trailing, spacing: 8) {
                    StreetValue(car: item.record.car, inline: true)
                    VehicleCard(car: item.record.car, compact: true)
                }
                .frame(width: width / scale)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { infoHeight = $0 }
                .scaleEffect(scale, anchor: .bottomTrailing)
                .frame(width: width, alignment: .trailing)
                .padding(.trailing, 18)
                .padding(.bottom, bottom)
                if failed {
                    Button { retry += 1 } label: { RoundGlyph(name: "arrow.clockwise", diameter: 44) }
                        .accessibilityLabel("重试")
                        .padding(.leading, 12).padding(.bottom, bottom)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .onDisappear { photo = nil }
        .task(id: active ? retry : nil) {
            guard active, photo == nil else { return }
            failed = false
            do {
                let loaded = try await gallery.photo(for: item)
                try Task.checkCancellation()
                photo = loaded
            } catch {
                guard !Task.isCancelled else { return }
                if let problem = error as? ScanProblem, [.login, .forbidden, .keychain].contains(problem) {
                    gallery.report(problem)
                } else {
                    failed = true
                }
            }
        }
    }

    // Keep the whole car visible in wide crops. Extend the same photo into the
    // empty space instead of zooming through the wheels or showing black bars.
    private func picture(_ image: UIImage, size: CGSize, center: CGFloat) -> some View {
        let height = max(1, size.width * image.size.height / image.size.width)
        let fade = min(0.16, 54 / height)
        return ZStack {
            Image(uiImage: item.thumbnail ?? image)
                .resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped().blur(radius: 26, opaque: true)
                .opacity(0.74)
            Image(uiImage: image)
                .resizable().scaledToFit()
                .frame(width: size.width, height: height)
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white, location: fade),
                        .init(color: .white, location: 1 - fade),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .position(x: size.width / 2, y: center)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}
