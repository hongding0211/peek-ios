import SwiftUI

// Original, fixed-width counter lettering. The narrow comma and overhanging
// dollar bars have their own metrics, independent of the system UI font.
struct CashCounter: View {
    let amount: String
    private static func advance(_ ch: Character) -> CGFloat {
        switch ch {
        case ",": 7
        case "$": 16
        default: 15
        }
    }
    private var width: CGFloat { amount.reduce(0) { $0 + Self.advance($1) } }

    var body: some View {
        Canvas { context, size in
            let factor = min((size.width - 4) / width, (size.height - 4) / 23)
            context.translateBy(x: size.width - width * factor - 1, y: (size.height - 23 * factor) / 2 + 2 * factor)
            context.scaleBy(x: factor, y: factor)
            var run = Path()
            var x = CGFloat.zero
            for ch in amount {
                run.addPath(Self.glyph(ch), transform: CGAffineTransform(translationX: x, y: 0))
                x += Self.advance(ch)
            }
            context.stroke(run, with: .color(.black.opacity(0.95)), style: StrokeStyle(lineWidth: 2.7, lineJoin: .round))
            context.fill(run, with: .color(.white), style: FillStyle(eoFill: true))
        }
        .frame(idealWidth: width * 1.15 + 4, maxWidth: width * 1.15 + 4, minHeight: 27, maxHeight: 27)
        .shadow(color: .black.opacity(0.85), radius: 0.6, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("街头身价 \(amount)"))
    }

    private static func glyph(_ char: Character) -> Path {
        var p = Path()
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat = 0.55) {
            p.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerSize: CGSize(width: radius, height: radius))
        }
        func polygon(_ v: [CGFloat]) {
            p.move(to: CGPoint(x: v[0], y: v[1]))
            for i in stride(from: 2, to: v.count, by: 2) { p.addLine(to: CGPoint(x: v[i], y: v[i+1])) }
            p.closeSubpath()
        }
        switch char {
        case "$":
            polygon([5,-2,9,-2,9,0,13,0,14,1,14,5.5,9,5.5,9,4,5,4,5,7,13,7,14,8,14,17,13,18,9,18,9,20,5,20,5,18,1,18,0,17,0,12.5,5,12.5,5,14,9,14,9,11,1,11,0,10,0,1,1,0,5,0])
        case "0": box(0,0,13,18,1.6); box(5,4,3,10)
        case "1": polygon([1,2,5,0,10,0,10,14,13,14,13,18,0,18,0,14,5,14,5,5.5,1,6.5])
        case "2": polygon([0,1,1,0,12,0,13,1,13,10,12,11,5,11,5,14,13,14,13,18,0,18,0,8,1,7,8,7,8,4,5,4,5,5.5,0,5.5])
        case "3": polygon([0,0,12,0,13,1,13,7.5,11.7,9,13,10.5,13,17,12,18,0,18,0,14,8,14,8,11,3,11,3,7,8,7,8,4,0,4])
        case "4": polygon([0,0,5,0,5,8,8,8,8,0,13,0,13,18,8,18,8,12,0,12])
        case "5": polygon([0,0,13,0,13,4,5,4,5,7,12,7,13,8,13,17,12,18,1,18,0,17,0,12.5,5,12.5,5,14,8,14,8,11,0,11])
        case "6": polygon([0,1.3,1.3,0,13,0,13,4,5,4,5,7,12,7,13,8,13,17,12,18,1,18,0,17]); box(5,11,3,3)
        case "7": polygon([0,0,13,0,13,4,8,18,2.5,18,7.5,4,0,4])
        case "8": box(0,0,13,18,1.65); box(5,4,3,3); box(5,11,3,3)
        case "9": polygon([1,0,12,0,13,1,13,17,12,18,0,18,0,14,8,14,8,11,1,11,0,10,0,1]); box(5,4,3,3)
        case ",": polygon([0,13,5,13,5,19,2,21,0,21,1,18,0,18])
        default: break
        }
        return p
    }
}
