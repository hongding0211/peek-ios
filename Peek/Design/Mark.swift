import CoreGraphics

enum PeekMark {
    // Unit-square paths for the app icon, in screen coordinates.
    static func eye(_ rect: CGRect) -> CGPath {
        let p = CGMutablePath()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        p.move(to: point(0.008, 0.58))
        p.addCurve(to: point(0.992, 0.42), control1: point(0.283, 0.09), control2: point(0.722, 0.085))
        p.addCurve(to: point(0.008, 0.58), control1: point(0.717, 0.91), control2: point(0.278, 0.915))
        p.closeSubpath()
        p.addEllipse(in: CGRect(origin: point(0.254, 0.254), size: CGSize(width: rect.width * 0.492, height: rect.height * 0.492)))
        p.addPath(flare(rect.insetBy(dx: rect.width * 0.296, dy: rect.height * 0.296)))
        return p
    }

    static func flare(_ rect: CGRect) -> CGPath {
        let p = CGMutablePath()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        p.move(to: point(0.59, 0))
        p.addCurve(to: point(1, 0.435), control1: point(0.61, 0.32), control2: point(0.67, 0.39))
        p.addCurve(to: point(0.41, 1), control1: point(0.63, 0.56), control2: point(0.565, 0.625))
        p.addCurve(to: point(0, 0.565), control1: point(0.39, 0.68), control2: point(0.33, 0.61))
        p.addCurve(to: point(0.59, 0), control1: point(0.37, 0.44), control2: point(0.435, 0.375))
        p.closeSubpath()
        return p
    }
}
