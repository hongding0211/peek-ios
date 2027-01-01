import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

struct ScanPhoto: @unchecked Sendable {
    let image: CGImage
    let aim: CGPoint

    enum Failure: Error { case unreadable }

    static func load(_ data: Data, aspect: CGFloat? = nil,
                     aim: CGPoint = CGPoint(x: 0.5, y: 0.5)) throws -> ScanPhoto {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1920,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              min(image.width, image.height) >= 64 else { throw Failure.unreadable }
        // Match AVCaptureVideoPreviewLayer.resizeAspectFill.
        if let aspect, aspect > 0 {
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let width = min(w, h * aspect), height = min(h, w / aspect)
            let rect = CGRect(x: (w - width) / 2, y: (h - height) / 2, width: width, height: height)
            if let visible = image.cropping(to: rect.integral) {
                return ScanPhoto(image: visible, aim: aim)
            }
        }
        return ScanPhoto(image: image, aim: aim)
    }

    func upload(for subject: Subject?) throws -> Data {
        // Keep some context for badges and mirrors, while selecting the same
        // vehicle that was lifted. ImageIO creates a new JPEG with no EXIF.
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var car = image
        if let box = subject?.bounds {
            let pad = max(box.width, box.height) * 0.13
            let rect = box.insetBy(dx: -pad, dy: -pad).integral.intersection(frame)
            if min(rect.width, rect.height) >= 128, let crop = image.cropping(to: rect) { car = crop }
        }
        for quality in [0.86, 0.65, 0.46] {
            let buffer = NSMutableData()
            guard let target = CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw Failure.unreadable
            }
            CGImageDestinationAddImage(target, car, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(target), buffer.length <= 3 << 20 { return buffer as Data }
        }
        throw Failure.unreadable
    }
}

struct Subject: @unchecked Sendable {
    let image: CGImage
    let illuminated: CGImage
    let backdrop: CGImage
    /// The crop in the upright source image, in pixels from the top left.
    let bounds: CGRect

    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func lift(_ photo: ScanPhoto) throws -> Subject? {
        #if !targetEnvironment(simulator)
        if let subject = try? vision(photo) { return subject }
        #endif
        try Task.checkCancellation()
        return try RoadMask.segment(photo)
    }

    static func vision(_ photo: ScanPhoto) throws -> Subject? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: photo.image, options: [:])
        try handler.perform([request])
        try Task.checkCancellation()
        guard let result = request.results?.first,
              let (id, unit) = bestInstance(in: result.instanceMask, aim: photo.aim),
              result.allInstances.contains(id) else { return nil }
        let buffer = try result.generateScaledMaskForImage(forInstances: IndexSet(integer: id), from: handler)
        let matte = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        return render(mask: matte, bounds: unit, photo: photo.image)
    }

    static func render(mask: CIImage, bounds unit: CGRect, photo: CGImage, coarse: Bool = false) -> Subject? {
        let source = CIImage(cgImage: photo)
        let rect = unit.applying(CGAffineTransform(scaleX: source.extent.width, y: source.extent.height))
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        // Scale with the detected object. The small semantic model has a rougher
        // boundary than Vision. Never blur the photograph or the JPEG we send.
        let span = min(rect.width, rect.height * 2.2)
        let inset = min(9, max(0.65, span * (coarse ? 0.004 : 0.002)))
        let feather = min(10, max(0.9, span * (coarse ? 0.0048 : 0.0032)))
        let pad = max(10, ceil(feather * 3))
        let crop = rect.insetBy(dx: -pad, dy: -pad).integral.intersection(source.extent)
        let ciRect = CGRect(x: crop.minX, y: source.extent.maxY - crop.maxY, width: crop.width, height: crop.height)
        guard !ciRect.isEmpty else { return nil }
        let raw = mask.cropped(to: source.extent)
        let guided: CIImage
        if coarse && span > 220 {
            // Use luminance edges in the full photo to guide the coarse silhouette.
            let factor = 220 / span
            let small = raw.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            guided = source.applyingFilter("CIEdgePreserveUpsampleFilter", parameters: [
                "inputSmallImage": small, "inputSpatialSigma": 4.5, "inputLumaSigma": 0.08
            ]).applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 2.2])
                .applyingFilter("CIColorClamp")
        } else {
            guided = raw
        }
        let soft = guided.cropped(to: source.extent).clampedToExtent()
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: inset])
            .applyingGaussianBlur(sigma: feather)
            .cropped(to: ciRect)
        // Reuse the same single-channel matte for both passes and the background.
        guard let alpha = context.createCGImage(soft, from: ciRect, format: .L8,
                                                colorSpace: CGColorSpace(name: CGColorSpace.linearGray)) else { return nil }
        let matte = CIImage(cgImage: alpha, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(translationX: ciRect.minX, y: ciRect.minY))
        let pixels = source.cropped(to: ciRect)
        func cut(_ image: CIImage) -> CIImage {
            image.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputMaskImageKey: matte, kCIInputBackgroundImageKey: CIImage.empty()
            ]).cropped(to: ciRect)
        }
        let shape = cut(pixels)
        guard let image = context.createCGImage(shape, from: ciRect) else { return nil }
        let light = cut(scannerLight(on: pixels))
        return Subject(image: image,
                       illuminated: context.createCGImage(light, from: ciRect) ?? image,
                       backdrop: background(behind: shape, photo: photo) ?? photo,
                       bounds: crop)
    }

    // Render the lighting once, in the vehicle's own coordinates. Screen blending
    // leaves highlights legible on glass, chrome and light paint.
    private static func scannerLight(on shape: CIImage) -> CIImage {
        let r = shape.extent
        let paint = shape.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.70])
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.84])
        let light = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: r.minX + 0.12 * r.width, y: r.maxY - 0.08 * r.height),
            "inputPoint1": CIVector(x: r.maxX - 0.12 * r.width, y: r.minY + 0.08 * r.height),
            "inputColor0": CIColor(red: 0, green: 0.35, blue: 0.47),
            "inputColor1": CIColor(red: 0.48, green: 0.01, blue: 0.31)
        ])?.outputImage
        guard let light else { return shape }
        return light.cropped(to: r)
            .applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: paint])
    }

    // Leave a soft background behind the cutout. Blur only the surroundings so
    // the car cannot appear a second time underneath the result card.
    private static func background(behind shape: CIImage, photo: CGImage) -> CGImage? {
        let scale = min(1, 192 / CGFloat(max(photo.width, photo.height)))
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        let small = CIImage(cgImage: photo).transformed(by: transform)
        let hole = shape.transformed(by: transform)
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 3])
        let street = small.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: hole])
            .cropped(to: small.extent).clampedToExtent()
        let surround = street.applyingGaussianBlur(sigma: max(6, hole.extent.height * 0.45))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
        let plate = street.applyingGaussianBlur(sigma: 3.6).composited(over: surround)
        return context.createCGImage(plate, from: small.extent.integral)
    }

    private struct Region {
        var weight: Double = 0
        var count = 0
        var left = Int.max, top = Int.max, right = 0, bottom = 0
    }

    /// Vision labels the low resolution mask with one byte per instance.
    /// Weight by distance from the reticle so a tap can select a second car.
    static func bestInstance(in mask: CVPixelBuffer, aim: CGPoint) -> (Int, CGRect)? {
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
        let stride = CVPixelBufferGetBytesPerRow(mask)
        var regions = [Region](repeating: Region(), count: 256)
        let dx2 = (0..<w).map { pow((Double($0) + 0.5) / Double(w) - aim.x, 2) }
        for y in 0..<h {
            let dy2 = pow((Double(y) + 0.5) / Double(h) - aim.y, 2)
            let row = bytes.advanced(by: y * stride)
            for x in 0..<w where row[x] != 0 {
                let id = Int(row[x])
                let distance = 0.006 + dx2[x] + dy2
                regions[id].weight += 1 / (distance * distance)
                regions[id].count += 1
                regions[id].left = min(x, regions[id].left)
                regions[id].top = min(y, regions[id].top)
                regions[id].right = max(x, regions[id].right)
                regions[id].bottom = y
            }
        }
        guard let id = regions.indices.filter({ regions[$0].count > w * h / 450 })
            .max(by: { regions[$0].weight < regions[$1].weight }) else { return nil }
        let r = regions[id]
        return (id, CGRect(x: CGFloat(r.left) / CGFloat(w), y: CGFloat(r.top) / CGFloat(h),
                           width: CGFloat(r.right - r.left + 1) / CGFloat(w),
                           height: CGFloat(r.bottom - r.top + 1) / CGFloat(h)))
    }
}
