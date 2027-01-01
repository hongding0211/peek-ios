// swiftc Peek/Design/Mark.swift Artwork/Icon.swift -o /tmp/peek-icon && /tmp/peek-icon
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main struct Icon {
    static func main() {
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096,
                          space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.translateBy(x: 0, y: 1024)
        c.scaleBy(x: 1, y: -1)
        func ink(_ hex: Int) -> CGColor {
            CGColor(red: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        let sky = CGGradient(colorsSpace: rgb, colors: [ink(0xffcc6b), ink(0xff6172), ink(0xf52b92), ink(0x8429da), ink(0x241884)] as CFArray,
                             locations: [0, 0.26, 0.49, 0.77, 1])!
        c.drawLinearGradient(sky, start: CGPoint(x: 365, y: -15), end: CGPoint(x: 640, y: 1050),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        let path = PeekMark.eye(CGRect(x: 99, y: 99, width: 826, height: 826))
        for (y, color, line) in [(27.0,0x0c0926,37.0), (10,0x6dfdfa,34), (0,0x180d2d,32), (0,0xfff9e9,0)] {
            c.saveGState()
            c.translateBy(x: 0, y: y)
            c.addPath(path)
            c.setLineJoin(.round)
            c.setFillColor(ink(color))
            c.setStrokeColor(ink(color))
            c.setLineWidth(line)
            c.drawPath(using: line == 0 ? .eoFill : .eoFillStroke)
            c.restoreGState()
        }
        let url = URL(fileURLWithPath: "Peek/Assets.xcassets/AppIcon.appiconset/Peek.png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, c.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(dest))
    }
}
