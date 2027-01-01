import SwiftUI
import AVFoundation

struct LiftStage: View {
    let photo: ScanPhoto
    let subject: Subject?
    let complete: Bool
    let analyzing: Bool
    let upperLimit: CGFloat
    let lowerLimit: CGFloat
    @State private var raised = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        GeometryReader { g in
            let screen = CGRect(origin: .zero, size: g.size)
            let aspect = CGSize(width: photo.image.width, height: photo.image.height)
            let fit = AVMakeRect(aspectRatio: aspect, insideRect: screen)
            let region = subject?.bounds ?? CGRect(origin: .zero, size: aspect)
            let ratio = fit.width / aspect.width
            let start = region.applying(CGAffineTransform(scaleX: ratio, y: ratio))
                .offsetBy(dx: fit.minX, dy: fit.minY)
            let band = CGRect(x: screen.width * 0.035, y: upperLimit, width: screen.width * 0.93,
                              height: max(82, lowerLimit - upperLimit))
            let target = AVMakeRect(aspectRatio: region.size, insideRect: band)
            let destination = raised || (reduce && complete) ? target : start

            ZStack {
                Color.black
                Image(decorative: photo.image, scale: 1)
                    .resizable().scaledToFill()
                    .frame(width: screen.width, height: screen.height)
                    .clipped().blur(radius: 24, opaque: true)
                    .opacity(0.6)
                Image(decorative: photo.image, scale: 1)
                    .resizable()
                    .frame(width: fit.width, height: fit.height)
                    .opacity(analyzing || complete ? 0.80 : 1)
                if complete {
                    Image(decorative: subject?.backdrop ?? photo.image, scale: 1)
                        .resizable().scaledToFill()
                        .frame(width: screen.width, height: screen.height)
                        .clipped()
                        .blur(radius: subject == nil ? 18 : 0, opaque: true)
                        .overlay(.black.opacity(0.22))
                        .transition(.opacity)
                }

                if let subject {
                    // Keep the matte registered to the photo until the card arrives.
                    Image(decorative: subject.image, scale: 1)
                        .resizable()
                        .opacity(complete ? 1 : 0)
                        .overlay {
                            if analyzing {
                                ScanLight(image: subject.illuminated)
                                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
                            }
                        }
                        .frame(width: destination.width, height: destination.height)
                        .shadow(color: .black.opacity(raised ? 0.48 : 0), radius: 15, y: raised ? 12 : 0)
                        .position(x: destination.midX, y: destination.midY)
                } else if complete {
                    // A close-up may have no separable foreground.
                    Image(decorative: photo.image, scale: 1)
                        .resizable()
                        .frame(width: target.width, height: target.height)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                        .position(x: target.midX, y: target.midY)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
            .animation(reduce ? nil : .easeOut(duration: 0.105), value: analyzing)
            .animation(reduce ? nil : .easeOut(duration: 0.105), value: complete)
            .animation(reduce ? nil : .timingCurve(0.22, 0.78, 0.26, 1, duration: 0.38), value: raised)
            .task(id: complete) {
                guard complete else { raised = false; return }
                // The clean background must cover the old car before we move it.
                if !reduce {
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                }
                raised = true
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A single soft front travels across the body. While Codex works, only the
/// strength of the reflected light changes. No per-frame image processing.
private struct ScanLight: View {
    let image: CGImage
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var filled = false
    @State private var resting = false

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .mask {
                GeometryReader { g in
                    LinearGradient(colors: [.white, .clear],
                                   startPoint: UnitPoint(x: 0.36, y: 0.10),
                                   endPoint: UnitPoint(x: 0.64, y: 0.90))
                        .frame(width: 3 * g.size.width, height: g.size.height)
                        .offset(x: reduce || filled ? 0 : -2 * g.size.width)
                }
            }
            .opacity(reduce ? 0.83 : (resting ? 0.70 : 1))
            .onAppear {
                guard !reduce else { return }
                withAnimation(.timingCurve(0.27, 0, 0.48, 1, duration: 0.78)) { filled = true }
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true).delay(0.82)) {
                    resting = true
                }
            }
    }
}
