import SwiftUI

enum Ink {
    static let night = Color(white: 0.05)
    static let mint = Color(red: 0.35, green: 1, blue: 0.87)
}

extension View {
    func inkEdge(width: CGFloat = 1, depth: CGFloat = 1) -> some View {
        self
            .shadow(color: .black, radius: 0, x: width)
            .shadow(color: .black, radius: 0, x: -width)
            .shadow(color: .black, radius: 0, y: -width)
            .shadow(color: .black, radius: 0, y: width + depth)
    }
}

struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .animation(.spring(duration: 0.23, bounce: 0.32), value: configuration.isPressed)
    }
}

extension View {
    @ViewBuilder func controlGlass<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }
}

struct RoundGlyph: View {
    let name: String
    var diameter: CGFloat = 49
    var body: some View {
        Image(systemName: name)
            .font(.system(size: diameter * 0.42, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: diameter, height: diameter)
            .controlGlass(Circle())
            .contentShape(Circle())
    }
}

struct Shutter: View {
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.43))
            Circle().strokeBorder(.white, lineWidth: 3)
            Circle().inset(by: 6).fill(.white)
        }
        .frame(width: 78, height: 78)
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .contentShape(Circle())
        .accessibilityLabel("扫车")
    }
}

struct Corners: Shape {
    var leg: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        for x in [r.minX, r.maxX] {
            for y in [r.minY, r.maxY] {
                let sx: CGFloat = x == r.minX ? 1 : -1, sy: CGFloat = y == r.minY ? 1 : -1
                p.move(to: CGPoint(x: x + sx * leg, y: y))
                p.addLine(to: CGPoint(x: x + sx * 3, y: y))
                p.addQuadCurve(to: CGPoint(x: x, y: y + sy * 3), control: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x, y: y + sy * leg))
            }
        }
        return p
    }
}

struct Aim: View {
    let detected: VehicleHint?
    let scanning: Bool
    let position: CGPoint
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Corners(leg: 10)
                    .stroke(lineWidth: 1.2)
                    .frame(width: 65, height: 37)
                    .foregroundStyle(.white.opacity(scanning ? 0.56 : 0.82))
                    .shadow(color: .black, radius: 1, y: 0.6)
                if scanning {
                    // Six short marks converge on the focus point as the brackets close.
                    ForEach(0..<6, id: \.self) { index in
                        Capsule()
                            .fill(Color(white: 0.8))
                            .frame(width: 2.5, height: 9)
                            .offset(y: -10)
                            .rotationEffect(.degrees(Double(index) * 60))
                            .shadow(color: .black.opacity(0.55), radius: 1, y: 0.5)
                    }
                    .transition(.opacity)
                } else {
                    Circle().fill(.white).frame(width: 3, height: 3).inkEdge(width: 0.5, depth: 0)
                }
                if let detected, !scanning {
                    Image(systemName: detected.symbol)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Ink.mint)
                        .inkEdge(width: 1)
                        .offset(y: -47)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .scaleEffect(scanning ? 0.7 : 1)
            .position(x: position.x * size.width, y: position.y * size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeOut(duration: 0.23), value: detected)
        .animation(reduce ? nil : .easeOut(duration: 0.18), value: scanning)
        .animation(.easeOut(duration: 0.15), value: position)
    }
}
