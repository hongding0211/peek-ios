import CoreML
import Vision
import CoreImage

// Apple Core ML Gallery's quantized DeepLabV3 is a small local alternative
// for environments where Vision's instance model is unavailable. Its Pascal
// VOC classes 6, 7 and 14 are bus, car and motorbike.
enum RoadMask {
    static func segment(_ photo: ScanPhoto) throws -> Subject? {
        guard let url = Bundle.main.url(forResource: "StreetMask", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        let model = try MLModel(contentsOf: url, configuration: config)
        let side = 513
        // Letterbox instead of squeezing a portrait photo into a square.
        let width = CGFloat(photo.image.width), height = CGFloat(photo.image.height)
        let length = max(width, height), step = length / CGFloat(side)
        let toPhoto = CGAffineTransform(a: step, b: 0, c: 0, d: step,
                                        tx: (width - length) / 2, ty: (height - length) / 2)
        let aim = CGPoint(x: photo.aim.x * width, y: photo.aim.y * height).applying(toPhoto.inverted())
        let input = try MLFeatureValue(cgImage: photo.image, pixelsWide: side, pixelsHigh: side,
                                       pixelFormatType: kCVPixelFormatType_32BGRA,
                                       options: [.cropAndScale: VNImageCropAndScaleOption.scaleFit.rawValue])
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": input]))
        guard let result = output.featureValue(for: "semanticPredictions")?.multiArrayValue,
              result.dataType == .int32, result.shape == [513, 513] else { return nil }
        let strideY = result.strides[0].intValue, strideX = result.strides[1].intValue
        var cells = [UInt8](repeating: 0, count: side * side)
        result.withUnsafeBytes { raw in
            let classes = raw.bindMemory(to: Int32.self)
            for y in 0..<side {
                for x in 0..<side {
                    switch classes[y * strideY + x * strideX] {
                    case 6, 7, 14: cells[y * side + x] = 1
                    default: break
                    }
                }
            }
        }
        try Task.checkCancellation()
        // Separate disconnected vehicles and keep the one under the reticle.
        var best = [Int](), score: Double = 0
        for start in cells.indices where cells[start] == 1 {
            var indices = [start], cursor = 0, weight = 0.0
            cells[start] = 0
            func visit(_ i: Int) {
                guard cells[i] == 1 else { return }
                cells[i] = 0
                indices.append(i)
            }
            while cursor < indices.count {
                let i = indices[cursor]
                cursor += 1
                let x = i % side, y = i / side
                let dx = (Double(x) - aim.x) / Double(side)
                let dy = (Double(y) - aim.y) / Double(side)
                let d = 0.006 + dx * dx + dy * dy
                weight += 1 / (d * d)
                if x > 0 { visit(i - 1) }
                if x + 1 < side { visit(i + 1) }
                if y > 0 { visit(i - side) }
                if y + 1 < side { visit(i + side) }
            }
            if indices.count > 600 && weight > score { best = indices; score = weight }
        }
        guard !best.isEmpty else { return nil }
        var l = side, t = side, r = 0, b = 0
        for i in best {
            cells[i] = 255
            l = min(l, i % side); r = max(r, i % side)
            t = min(t, i / side); b = max(b, i / side)
        }
        let box = CGRect(x: l, y: t, width: r - l + 1, height: b - t + 1)
            .applying(toPhoto)
            .applying(CGAffineTransform(scaleX: 1 / width, y: 1 / height))
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !box.isNull else { return nil }
        let mask = CIImage(bitmapData: Data(cells), bytesPerRow: side, size: CGSize(width: side, height: side),
                           format: .L8, colorSpace: nil)
            .transformed(by: toPhoto)
        return Subject.render(mask: mask, bounds: box, photo: photo.image, coarse: true)
    }
}
