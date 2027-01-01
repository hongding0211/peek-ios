import SwiftUI

@main
struct PeekApp: App {
    var body: some Scene { WindowGroup { ScannerView() } }
}

enum HUDLayout {
    // In portrait a corner camera can reserve a trailing strip instead
    // of a top inset. Clear it vertically so the lower controls stay centered.
    static func topInset(_ safe: EdgeInsets) -> CGFloat {
        max(20, safe.top + 8, safe.leading, safe.trailing)
    }
}

struct ScannerView: View {
    @StateObject private var camera = Camera()
    @StateObject private var scan = Scan()
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.openURL) private var openURL
    @State private var history = false
    @State private var aim = CGPoint(x: 0.5, y: 0.5)
    @State private var bottomHeight: CGFloat = 0
    @State private var preview: UIImage?

    private var cameraActive: Bool {
        !scan.active && scene == .active && !history && !scan.signIn
    }

    private var sample: Bool { camera.mode == .sample }
    private var scanning: Bool { scan.active && scan.card == nil && scan.failure == nil }
    private var busy: Bool { camera.taking || scan.preparing }
    private var transition: AnyTransition { reduce ? .opacity : .move(edge: .bottom).combined(with: .opacity) }

    var body: some View {
        GeometryReader { outside in
            GeometryReader { g in
                let size = g.size
                let insets = outside.safeAreaInsets
                let top = HUDLayout.topInset(insets)
                let bottom = max(24, insets.bottom + 7)
                let compact = size.height - top - bottom < 655
                let footer = bottomHeight > 170 ? bottomHeight : (compact ? 281.0 : 341.0)
                ZStack {
                    Ink.night
                    cameraBackground(size)
                    if let photo = scan.photo {
                        LiftStage(photo: photo, subject: scan.subject,
                                  complete: scan.card != nil, analyzing: scanning,
                                  upperLimit: top + (compact ? 55 : 82),
                                  lowerLimit: size.height - bottom - footer - (compact ? 12 : 22))
                        .transition(.opacity)
                    }
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.41), location: 0),
                        .init(color: .clear, location: 0.22),
                        .init(color: .clear, location: 0.64),
                        .init(color: .black.opacity(0.55), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
                    if scan.card == nil && (camera.mode == .live || sample) && scan.failure == nil {
                        Aim(detected: sample ? .car : camera.detected,
                            scanning: busy || scan.photo != nil, position: scan.photo?.aim ?? aim)
                        .transition(.opacity)
                    }
                    VStack(spacing: 0) {
                        header
                        Spacer(minLength: 0)
                        controls(size: size, compact: compact)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomHeight = $0 }
                    }
                    .padding(.top, top)
                    .padding(.bottom, bottom)
                    .padding(.horizontal, 18)
                    .animation(reduce ? nil : .spring(duration: 0.42, bounce: 0.06).delay(scan.card == nil ? 0 : 0.12), value: scan.card != nil)
                    .animation(.easeOut(duration: 0.2), value: scan.active)
                    .animation(.easeOut(duration: 0.18), value: scan.failure)
                }
                .frame(width: size.width, height: size.height)
                .clipped()
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 32).onEnded { value in
                    if scan.active, value.translation.height > 80, abs(value.translation.width) < value.translation.height {
                        again()
                    }
                })
            }
            .ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .buttonStyle(Press())
        .task(id: cameraActive) { await camera.setActive(cameraActive) }
        .task(id: camera.mode) {
            if sample, preview == nil, let url = Bundle.main.url(forResource: "OceanDrive", withExtension: "jpg") {
                preview = UIImage(contentsOfFile: url.path)
            }
        }
        .sheet(isPresented: $history) {
            HistoryView(samples: scan.samples)
                .buttonStyle(.automatic)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $scan.signIn) {
            SignIn {
                scan.signIn = false
                scan.retry()
            }
            .buttonStyle(.automatic)
        }
    }

    @ViewBuilder private func cameraBackground(_ size: CGSize) -> some View {
        if camera.mode == .live {
            Viewfinder(camera: camera) { aim = $0 }
                .allowsHitTesting(!scan.active)
        } else if let preview, sample {
            ZStack {
                Image(uiImage: preview).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped().blur(radius: 22, opaque: true)
                Image(uiImage: preview).resizable().aspectRatio(contentMode: size.width / size.height >= 0.56 ? .fill : .fit)
                    .frame(width: size.width, height: size.height).clipped()
            }
            .frame(width: size.width, height: size.height)
        } else {
            if camera.mode == .starting {
                ProgressView().tint(.gray)
            } else {
                Text(LocalizedStringKey(camera.mode == .denied ? "在设置中启用相机" : "相机不可用"))
                    .foregroundStyle(.secondary).font(.headline)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            Spacer()
            if let card = scan.card {
                StreetValue(car: card).transition(.opacity)
            } else if scan.active {
                Button(action: again) { RoundGlyph(name: "xmark", diameter: 44) }
                    .accessibilityLabel("取消扫描")
            } else if sample {
                Text("样车").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.black.opacity(0.42), in: Capsule()).padding(.top, 6)
            }
        }
    }

    @ViewBuilder private func controls(size: CGSize, compact: Bool) -> some View {
        if let car = scan.card {
            VStack(alignment: .trailing, spacing: compact ? 6 : 11) {
                VehicleCard(car: car, compact: compact)
                Button(action: again) {
                    HStack(spacing: 7) {
                        Text("返回").font(.custom("BarlowCondensed-Bold", fixedSize: 17))
                        Circle().strokeBorder(.white, lineWidth: 3.6).frame(width: 19, height: 19)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.white)
                    .inkEdge(width: 1, depth: 0.5)
                    .padding(.leading, 16).frame(height: 44).contentShape(Rectangle())
                }
            }
            .frame(maxWidth: compact ? 330 : 366)
            .transition(transition)
        } else if let problem = scan.failure {
            VStack(spacing: 18) {
                Text(LocalizedStringKey(problem.message))
                    .font(.system(size: 18, weight: .bold))
                    .inkEdge()
                Button {
                    switch problem {
                    case .image, .noVehicle: again()
                    case .login, .forbidden, .keychain: scan.signIn = true
                    default: scan.retry()
                    }
                } label: {
                    Text(LocalizedStringKey(actionName(for: problem)))
                        .font(.headline).foregroundStyle(.white)
                        .padding(.horizontal, 26).frame(height: 49)
                        .controlGlass(Capsule())
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 24)
        } else if scanning {
            HStack(spacing: 10) {
                ProgressView().tint(Color(white: 0.76)).controlSize(.small)
                Text("扫描中").font(.system(size: 15, weight: .bold))
            }
            .padding(.horizontal, 20).frame(height: 44)
            .background(.black.opacity(0.45), in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.bottom, compact ? 22 : 50)
        } else {
            VStack(spacing: 20) {
                if camera.mode == .live {
                    Button {
                        camera.setZoom(camera.zoom < 1.5 ? 2 : 1)
                    } label: {
                        Text(Double(camera.zoom).formatted(.number.precision(.fractionLength(0...1))) + "×")
                            .font(.system(size: 15, weight: .heavy, design: .rounded)).monospacedDigit()
                            .foregroundStyle(.white)
                            .frame(minWidth: 44, minHeight: 44)
                            .controlGlass(Capsule())
                    }
                    .accessibilityLabel("切换焦距")
                }
                ZStack {
                    HStack {
                        Button { history = true } label: { RoundGlyph(name: "clock.arrow.circlepath") }
                            .accessibilityLabel("扫描记录")
                        Spacer()
                        if camera.hasTorch, camera.mode == .live {
                            Button { camera.toggleLight() } label: {
                                RoundGlyph(name: camera.lighting ? "bolt.fill" : "bolt.slash.fill")
                            }
                            .accessibilityLabel(Text(LocalizedStringKey(camera.lighting ? "关闭补光" : "打开补光")))
                        } else if camera.mode == .denied {
                            Button { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                                label: { RoundGlyph(name: "camera.fill") }
                                .accessibilityLabel("在设置中启用相机")
                        } else if camera.mode == .unavailable {
                            Button { Task { await camera.setActive(true) } } label: { RoundGlyph(name: "arrow.clockwise") }
                                .accessibilityLabel("重启相机")
                        }
                    }
                    .frame(maxWidth: 301)
                    Button { shutter(size: size) } label: {
                        Shutter()
                    }
                    .accessibilityLabel(Text(LocalizedStringKey(sample ? "试扫样车" : "扫车")))
                    .disabled(camera.mode != .live && !sample)
                    .opacity(camera.mode == .live || sample ? 1 : 0.35)
                }
                .padding(.bottom, compact ? 6 : 18)
            }
            .frame(maxWidth: .infinity)
            .disabled(busy)
        }
    }

    private func actionName(for problem: ScanProblem) -> String {
        switch problem {
        case .noVehicle, .image: "重新拍摄"
        case .login, .forbidden, .keychain: "连接"
        default: "重试"
        }
    }

    private func shutter(size: CGSize) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if sample {
            let data = Bundle.main.url(forResource: "OceanDrive", withExtension: "jpg").flatMap { try? Data(contentsOf: $0) }
            let aspect = size.width / size.height
            scan.start(data, aspect: aspect >= 0.56 ? aspect : nil, sample: true)
        } else {
            let target = aim
            camera.capture { data in
                scan.start(data, aspect: size.width / size.height, aim: target)
            }
        }
    }

    private func again() {
        aim = CGPoint(x: 0.5, y: 0.5)
        withAnimation(.easeOut(duration: reduce ? 0.05 : 0.22)) { scan.reset() }
    }
}
