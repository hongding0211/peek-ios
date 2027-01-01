import SwiftUI

@MainActor final class Scan: ObservableObject {
    @Published private(set) var photo: ScanPhoto?
    @Published private(set) var subject: Subject?
    @Published private(set) var card: Vehicle?
    @Published private(set) var failure: ScanProblem?
    @Published private(set) var preparing = false
    @Published var signIn = false

    #if targetEnvironment(simulator)
    private(set) var samples: [ScanRecord]? = ProcessInfo.processInfo.arguments.contains("-PeekUseServer") ? nil : []
    #else
    let samples: [ScanRecord]? = nil
    #endif
    private var scanID = UUID()
    private var upload: Data?
    private var task: Task<Void, Never>?

    var active: Bool { photo != nil || preparing || failure != nil }

    func start(_ input: Data?, aspect: CGFloat? = nil, aim: CGPoint = .init(x: 0.5, y: 0.5), sample: Bool = false) {
        reset()
        scanID = UUID()
        preparing = true
        task = Task {
            do {
                let prepared = try await Task.detached(priority: .userInitiated) {
                    guard let input else { throw ScanProblem.image }
                    return try ScanPhoto.load(input, aspect: aspect, aim: aim)
                }.value
                try Task.checkCancellation()
                photo = prepared
                preparing = false
                let cut = await Task.detached(priority: .userInitiated) { try? Subject.lift(prepared) }.value
                try Task.checkCancellation()
                subject = cut
                if sample, samples != nil {
                    try await Task.sleep(for: .milliseconds(1550))
                    guard let url = Bundle.main.url(forResource: "OceanDrive", withExtension: "json") else { throw ScanProblem.image }
                    let result = try Vehicle.decode(Data(contentsOf: url))
                    #if targetEnvironment(simulator)
                    let crop = try prepared.upload(for: cut)
                    let record = ScanRecord(id: Int64((samples?.count ?? 0) + 1),
                                            scannedAt: Int64(Date().timeIntervalSince1970 * 1000),
                                            car: result, thumbnail: crop)
                    samples?.insert(record, at: 0)
                    #endif
                    show(result)
                } else {
                    let jpeg = try await Task.detached(priority: .userInitiated) { try prepared.upload(for: cut) }.value
                    try Task.checkCancellation()
                    upload = jpeg
                    try await submit(jpeg)
                }
            } catch { handle(error) }
        }
    }

    func retry() {
        guard let upload else { reset(); return }
        task?.cancel()
        failure = nil
        task = Task {
            do { try await submit(upload) } catch { handle(error) }
        }
    }

    private func submit(_ jpeg: Data) async throws {
        let response = try await ScanAPI.scan(jpeg, id: scanID)
        try Task.checkCancellation()
        show(response)
    }

    private func show(_ result: Vehicle) {
        upload = nil
        card = result
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func handle(_ error: Error) {
        guard !Task.isCancelled else { return }
        preparing = false
        let reason = error is ScanPhoto.Failure ? .image : (error as? ScanProblem ?? .unavailable)
        failure = reason
        if reason == .login { signIn = true }
    }

    func reset() {
        task?.cancel()
        task = nil
        signIn = false
        upload = nil
        photo = nil
        subject = nil
        failure = nil
        card = nil
        preparing = false
    }
}
