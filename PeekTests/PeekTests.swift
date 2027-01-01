import XCTest
import SwiftUI
import CoreVideo
import CoreImage
import ImageIO
@testable import Peek

final class PeekTests: XCTestCase {
    func sample(_ ext: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "OceanDrive", withExtension: ext)))
    }

    func testVehicleHints() {
        XCTAssertEqual(VehicleHint.match([("vehicle", 0.9), ("motorcycle", 0.75)]), .motorcycle)
        XCTAssertEqual(VehicleHint.match([("scooter", 0.6)]), .motorcycle)
        for label in ["automobile", "bus", "suv", "sportscar", "semi_truck", "van"] {
            XCTAssertEqual(VehicleHint.match([(label, 0.8)]), .car)
        }
        XCTAssertNil(VehicleHint.match([("bicycle", 0.7), ("car", 0.12)]))
    }

    func testHistoryPayload() throws {
        let sample = try JSONSerialization.jsonObject(with: sample("json")) as! [String: Any]
        let record: [String: Any] = ["car": try XCTUnwrap(sample["car"]), "id": 123,
                                     "scannedAt": 1750000000123, "thumbnail": "AQID"]
        let data = try JSONSerialization.data(withJSONObject: ["items": [record], "next": 123])
        let page = try JSONDecoder().decode(HistoryPage.self, from: data)
        let item = try XCTUnwrap(page.items.first)
        XCTAssertEqual(item.id, page.next)
        XCTAssertEqual(item.date.timeIntervalSince1970, 1750000000.123, accuracy: 0.001)
        XCTAssertEqual(item.thumbnail, Data([1, 2, 3]))
        XCTAssertEqual(item.car.generation, "964")
        let empty = try JSONDecoder().decode(HistoryPage.self, from: Data(#"{"items":[]}"#.utf8))
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertNil(empty.next)
        XCTAssertNil(Bundle.main.infoDictionary?["NSPhotoLibraryUsageDescription"])
        XCTAssertNil(Bundle.main.infoDictionary?["NSPhotoLibraryAddUsageDescription"])
    }

    func testCompleteCard() throws {
        let car = try Vehicle.decode(sample("json"))
        XCTAssertEqual(car.power, 250)
        XCTAssertEqual(car.price, "$115,000")
        XCTAssertEqual(car.acceleration, "5.7")
        XCTAssertThrowsError(try Vehicle.decode(Data(#"{"car":null}"#.utf8))) {
            XCTAssertEqual($0 as? ScanProblem, .noVehicle)
        }
        let raw = try String(decoding: sample("json"), as: UTF8.self)
        XCTAssertThrowsError(try Vehicle.decode(Data(raw.replacingOccurrences(of: "250", with: "0").utf8)))
        XCTAssertThrowsError(try Vehicle.decode(Data(raw.replacingOccurrences(of: "5.7", with: #""5-6""#).utf8)))
    }

    func testLiftOnCar() throws {
        let photo = try ScanPhoto.load(sample("jpg"))
        let car = try XCTUnwrap(Subject.lift(photo))
        XCTAssertTrue(car.bounds.contains(CGPoint(x: 470, y: 863)))
        XCTAssertLessThan(car.bounds.height, CGFloat(photo.image.height) * 0.42)
        XCTAssertEqual(car.illuminated.width, car.image.width)
        XCTAssertEqual(car.illuminated.height, car.image.height)
        XCTAssertLessThanOrEqual(max(car.backdrop.height, car.backdrop.width), 192)
        XCTAssertEqual(Double(car.backdrop.width) / Double(car.backdrop.height),
                       Double(photo.image.width) / Double(photo.image.height), accuracy: 0.01)
        let crop = try ScanPhoto.load(photo.upload(for: car))
        XCTAssertLessThan(crop.image.height, photo.image.height)
    }

    func testOnlyTheMatteIsFeathered() throws {
        let extent = CGRect(x: 0, y: 0, width: 600, height: 300)
        let box = CGRect(x: 60, y: 45, width: 480, height: 210)
        let matte = CIImage(color: .white).cropped(to: box).composited(over: CIImage(color: .black))
        let paint = CIImage(color: CIColor(red: 1, green: 0.25, blue: 0.05)).cropped(to: extent)
        let context = CIContext()
        let original = try XCTUnwrap(context.createCGImage(paint, from: extent))
        let unit = CGRect(x: 0.1, y: 0.15, width: 0.8, height: 0.7)
        for coarse in [false, true] {
            let car = try XCTUnwrap(Subject.render(mask: matte, bounds: unit, photo: original, coarse: coarse))
            func alphaRow(_ image: CGImage) -> [UInt8] {
                var row = [UInt8](repeating: 0, count: image.width * 4)
                let line = CGRect(x: 0, y: image.height / 2, width: image.width, height: 1)
                context.render(CIImage(cgImage: image), toBitmap: &row, rowBytes: row.count,
                               bounds: line, format: .RGBA8, colorSpace: nil)
                return stride(from: 3, to: row.count, by: 4).map { row[$0] }
            }
            let alpha = alphaRow(car.image)
            XCTAssertEqual(alpha, alphaRow(car.illuminated))
            let edge = Int(box.minX - car.bounds.minX)
            XCTAssertEqual(alpha[0], 0)
            XCTAssertEqual(alpha[alpha.count / 2], 255)
            XCTAssertLessThan(alpha[edge], 170)
            XCTAssertGreaterThan(alpha[edge], 0)
            XCTAssertGreaterThan(alpha[edge + 2], alpha[edge])
            XCTAssertGreaterThan(alpha[edge + 8], 246)
        }
    }

    func testVisibleAreaAndCleanJPEG() throws {
        let photo = try ScanPhoto.load(sample("jpg"), aspect: 0.72)
        XCTAssertEqual(Double(photo.image.width) / Double(photo.image.height), 0.72, accuracy: 0.002)
        let data = try photo.upload(for: nil)
        XCTAssertLessThan(data.count, 3 << 20)
        let src = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let fields = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        XCTAssertNil(fields[kCGImagePropertyGPSDictionary])
        XCTAssertThrowsError(try ScanPhoto.load(Data()))
    }

    func testReticleChoosesAnInstance() throws {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 80, 50, kCVPixelFormatType_OneComponent8, nil, &buffer), kCVReturnSuccess)
        let mask = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(mask, [])
        let cells = try XCTUnwrap(CVPixelBufferGetBaseAddress(mask)).assumingMemoryBound(to: UInt8.self)
        for y in 0..<50 {
            for x in 0..<80 {
                cells[y * CVPixelBufferGetBytesPerRow(mask) + x] = x < 25 ? 1 : (x > 40 ? 2 : 0)
            }
        }
        CVPixelBufferUnlockBaseAddress(mask, [])
        let left = try XCTUnwrap(Subject.bestInstance(in: mask, aim: CGPoint(x: 0.2, y: 0.5)))
        let right = try XCTUnwrap(Subject.bestInstance(in: mask, aim: CGPoint(x: 0.6, y: 0.5)))
        XCTAssertEqual(left.0, 1)
        XCTAssertEqual(right.0, 2)
        XCTAssertEqual(left.1.width, 25.0 / 80, accuracy: 0.001)
    }

    func testServerConfiguration() throws {
        let key = UUID().uuidString
        let config = try XCTUnwrap(Credentials(address: "https://example.org/peek/", key: "  \(key)\n"))
        XCTAssertEqual(config.base.absoluteString, "https://example.org/peek/api")
        XCTAssertEqual(config.token, key)
        for address in ["", "http://example.org", "https://user@example.org", "https://example.org?key=abc",
                        "https://example.org#test", "file:///tmp", "https://"] {
            XCTAssertNil(Credentials(address: address, key: key))
        }
        XCTAssertNil(Credentials(address: "https://example.org", key: key + "\nheader"))
        XCTAssertNil(Credentials(address: "https://example.org", key: ""))
        #if targetEnvironment(simulator)
        XCTAssertNotNil(Credentials(address: "http://127.0.0.1:8787", key: key))
        #endif
    }

    func testAppNamesFollowSystemLanguage() throws {
        let titles = ["zh-Hans": "爽窥", "zh-Hant": "爽窺", "en": "Peek"]
        for (language, name) in titles {
            let url = try XCTUnwrap(Bundle.main.url(forResource: language, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: url))
            for key in ["CFBundleDisplayName", "CFBundleName"] {
                XCTAssertEqual(bundle.localizedString(forKey: key, value: nil, table: "InfoPlist"), name)
            }
        }
        let active = try XCTUnwrap(Bundle.main.preferredLocalizations.first)
        let expected = try XCTUnwrap(titles[active])
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, expected)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, expected)
    }

    @MainActor func testLocalizedCardsAndPortraitClearance() throws {
        let screens: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (320, 568, 20, 0, 0), (375, 667, 20, 0, 0), (375, 812, 44, 0, 34),
            (393, 852, 59, 0, 34), (420, 912, 68, 0, 34), (466, 678, 0, 84, 34),
            (440, 956, 62, 0, 34), (690, 730, 72, 0, 24)
        ]
        var keys: Set<String>?
        for lang in ["en", "zh-Hans", "zh-Hant"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: lang, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: url))
            let dictionary = try XCTUnwrap(NSDictionary(contentsOf: url.appendingPathComponent("Localizable.strings")) as? [String:String])
            let current = Set(dictionary.keys)
            XCTAssertEqual(current, keys ?? current)
            keys = current
            let car = try Vehicle.decode(Data(contentsOf: url.appendingPathComponent("OceanDrive.json")))
            XCTAssertEqual(car.make, ["zh-Hans": "保时捷", "zh-Hant": "保時捷", "en": "Porsche"][lang])
            XCTAssertEqual(car.model, lang == "en" ? "911 Carrera 2" : "911 卡雷拉 2")
            XCTAssertEqual(car.generation, "964")
            XCTAssertFalse(bundle.localizedString(forKey: "返回", value: "", table: nil).isEmpty)
            XCTAssertEqual(car.drive, "RWD")
            for (width, height, top, edge, bottom) in screens {
                let safe = EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: edge)
                let clearance = HUDLayout.topInset(safe)
                XCTAssertGreaterThanOrEqual(clearance, max(top, edge))
                let available = height - clearance - max(24, bottom + 7)
                let compact = available < 655
                let body = VehicleCard(car: car, compact: compact).environment(\.locale, Locale(identifier: lang))
                let controller = UIHostingController(rootView: body)
                let proposal = CGSize(width: min(compact ? 330 : 366, width - 36), height: 999)
                let size = controller.sizeThatFits(in: proposal)
                XCTAssertLessThanOrEqual(size.width, proposal.width + 1)
                XCTAssertLessThanOrEqual(size.height + 55 + 55 + 90, available)
            }
        }
        for name in ["BarlowCondensed-Bold", "BarlowCondensed-ExtraBold"] {
            XCTAssertNotNil(UIFont(name: name, size: 16))
        }
        for name in ["car.fill","wallet.bifold.fill","clock.arrow.circlepath","motorcycle.fill","bolt.slash.fill","bolt.fill"] {
            XCTAssertNotNil(UIImage(systemName: name))
        }
    }

    @MainActor func testCancelledScanCannotReplaceNextScreen() async throws {
        let scan = Scan()
        scan.start(try sample("jpg"), sample: true)
        scan.reset()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(scan.active)
        XCTAssertNil(scan.card)
        XCTAssertNil(scan.failure)
    }
}
