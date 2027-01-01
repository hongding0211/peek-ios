import Foundation
import Security

struct Vehicle: Decodable, Equatable, Sendable {
    let make, model, generation: String
    let year: Int
    let body, engine, drive: String
    let power: Int
    let sprint: Double
    let value, stars: Int
    var driveText: String { NSLocalizedString(drive, comment: "Drive layout") }

    var price: String { "$" + value.formatted(.number.locale(Locale(identifier: "en_US"))) }
    var acceleration: String { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), sprint) }

    static func decode(_ data: Data) throws -> Vehicle {
        struct Envelope: Decodable { let car: Vehicle? }
        guard let car = try JSONDecoder().decode(Envelope.self, from: data).car else { throw ScanProblem.noVehicle }
        guard (1...6).contains(car.stars), car.sprint > 0, car.value > 0, car.power > 0,
              [car.make, car.model, car.generation, car.body, car.engine, car.drive].allSatisfy({ !$0.isEmpty })
        else { throw ScanProblem.unavailable }
        return car
    }
}

struct ScanRecord: Decodable, Identifiable, Sendable {
    let id: Int64
    let scannedAt: Int64
    let car: Vehicle
    let thumbnail: Data

    var date: Date { Date(timeIntervalSince1970: Double(scannedAt) / 1000) }
}

struct HistoryPage: Decodable, Sendable {
    let items: [ScanRecord]
    let next: Int64?
}

enum ScanProblem: Error, Equatable {
    case noVehicle, unavailable, login, forbidden, busy, keychain, image

    var message: String {
        switch self {
        case .noVehicle: "没扫到车，换个角度试试"
        case .unavailable: "信号断了，再试一次"
        case .login: "连接后继续扫车"
        case .forbidden: "访问密钥无效"
        case .busy: "上一辆还在扫，稍等一下"
        case .keychain: "连接信息保存失败"
        case .image: "拍摄失败，请重拍"
        }
    }
}

struct Credentials: Codable, Sendable, Equatable {
    let base: URL
    let token: String

    init?(address: String, key: String) {
        let raw = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw, encodingInvalidCharacters: false),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              (16...256).contains(token.utf8.count),
              token.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        if url.scheme?.lowercased() != "https" {
            #if targetEnvironment(simulator)
            guard url.scheme == "http", ["localhost", "127.0.0.1"].contains(host) else { return nil }
            #else
            return nil
            #endif
        }
        self.base = url.appendingPathComponent("api")
        self.token = token
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Peek") + ".server",
         kSecAttrAccount as String: "session"]
    }

    static func read() throws -> Credentials {
        var query = Self.query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { throw ScanProblem.login }
        guard status == errSecSuccess, let data = item as? Data else { throw ScanProblem.keychain }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        let query = Self.query
        let changes = [kSecValueData as String: try JSONEncoder().encode(self)]
        var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query.merging(changes) { _, value in value }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess { throw ScanProblem.keychain }
    }
}

// A redirect must never replay a photograph or a key at another endpoint.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

enum ScanAPI {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 100
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    static func connect(_ credentials: Credentials) async throws {
        struct Session: Decodable { let ok: Bool }
        let data = try await send("session", credentials: credentials)
        guard try JSONDecoder().decode(Session.self, from: data).ok else { throw ScanProblem.forbidden }
        try Task.checkCancellation()
        try credentials.save()
    }

    static func scan(_ jpeg: Data, id: UUID) async throws -> Vehicle {
        let data = try await send("scan", jpeg: jpeg, scanID: id)
        return try Vehicle.decode(data)
    }

    static func history(before: Int64? = nil) async throws -> HistoryPage {
        let data = try await send("history", before: before)
        return try JSONDecoder().decode(HistoryPage.self, from: data)
    }

    static func photo(id: Int64) async throws -> Data {
        try await send("history/\(id)/photo", accept: "image/jpeg")
    }

    private static func send(_ path: String, credentials: Credentials? = nil,
                             jpeg: Data? = nil, scanID: UUID? = nil, before: Int64? = nil,
                             accept: String = "application/json") async throws -> Data {
        let account = try credentials ?? Credentials.read()
        var url = account.base.appendingPathComponent(path)
        if let before { url = url.appending(queryItems: [URLQueryItem(name: "before", value: String(before))]) }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + account.token, forHTTPHeaderField: "Authorization")
        request.setValue(Bundle.main.preferredLocalizations.first ?? "en", forHTTPHeaderField: "Accept-Language")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let jpeg, let scanID {
            request.httpMethod = "POST"
            request.httpBody = jpeg
            request.setValue(scanID.uuidString, forHTTPHeaderField: "X-Scan-ID")
            request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url == url else { throw ScanProblem.unavailable }
        if credentials == nil, try Credentials.read() != account { throw CancellationError() }
        switch http.statusCode {
        case 200: return data
        case 401, 403: throw ScanProblem.forbidden
        case 429: throw ScanProblem.busy
        case 400, 413, 415: throw ScanProblem.image
        default: throw ScanProblem.unavailable
        }
    }
}
