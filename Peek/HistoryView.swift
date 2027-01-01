import SwiftUI

struct HistoryView: View {
    // The simulator's sample drive never reads or writes an account's archive.
    let samples: [ScanRecord]?
    @State private var page: HistoryPage?
    @State private var path: [Int64] = []
    @State private var loading = false
    @State private var failure: ScanProblem?
    @State private var signingIn = false
    @State private var revision = 0

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let page, !page.items.isEmpty {
                    List {
                        ForEach(page.items) { record in
                            NavigationLink(value: record.id) {
                                RecordLabel(record: record)
                            }
                            .listRowBackground(Color.clear)
                        }
                        if let next = page.next {
                            Group {
                                if failure != nil {
                                    Button("重试") { Task { await load(before: next) } }
                                } else {
                                    ProgressView().tint(.gray)
                                        .task(id: next) { await load(before: next) }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.plain)
                    .refreshable { await load() }
                } else if let failure {
                    let login = failure == .login || failure == .forbidden || failure == .keychain
                    ContentUnavailableView {
                        Text(LocalizedStringKey(failure == .login ? "连接后查看记录" : failure.message))
                    } actions: {
                        Button(LocalizedStringKey(login ? "连接" : "重试")) {
                            if login { signingIn = true }
                            else { revision += 1 }
                        }
                        .buttonStyle(.bordered)
                    }
                } else if page != nil {
                    ContentUnavailableView("还没有扫描记录", systemImage: "clock.arrow.circlepath")
                } else {
                    ProgressView().tint(.gray)
                }
            }
            .navigationTitle("扫描记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if samples == nil, page != nil || failure == .unavailable {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { signingIn = true } label: { Image(systemName: "server.rack") }
                            .accessibilityLabel("连接服务器")
                            .disabled(loading)
                    }
                }
            }
            .navigationDestination(for: Int64.self) { id in
                if let record = page?.items.first(where: { $0.id == id }) {
                    RecordDetail(record: record, sample: samples != nil, accountError: invalidate)
                }
            }
        }
        .tint(.white)
        .task(id: revision) { await load() }
        .sheet(isPresented: $signingIn) {
            SignIn {
                page = nil
                path = []
                signingIn = false
                revision += 1
            }
        }
    }

    private func invalidate(_ problem: ScanProblem) {
        path = []
        page = nil
        failure = problem
        if problem == .login { signingIn = true }
    }

    private func load(before: Int64? = nil) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        failure = nil
        if let samples {
            page = HistoryPage(items: samples, next: nil)
            return
        }
        do {
            let result = try await ScanAPI.history(before: before)
            try Task.checkCancellation()
            if let before {
                guard let previous = page, previous.next == before else { return }
                page = HistoryPage(items: previous.items + result.items, next: result.next)
            } else {
                page = result
            }
        } catch {
            guard !Task.isCancelled else { return }
            let problem = error as? ScanProblem ?? .unavailable
            if problem == .login || problem == .forbidden || problem == .keychain {
                invalidate(problem)
            } else {
                failure = problem
            }
        }
    }
}

private struct RecordLabel: View {
    let record: ScanRecord

    var body: some View {
        HStack(spacing: 14) {
            if let image = UIImage(data: record.thumbnail) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 92, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "\(record.car.make) \(record.car.model)")
                    .font(.custom("BarlowCondensed-Bold", size: 20))
                    .lineLimit(2).minimumScaleFactor(0.8)
                Text(record.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

private struct RecordDetail: View {
    let record: ScanRecord
    let sample: Bool
    let accountError: (ScanProblem) -> Void
    @State private var photo: UIImage?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 620
            ScrollView {
                VStack(alignment: .trailing, spacing: compact ? 12 : 18) {
                    ZStack(alignment: .bottomTrailing) {
                        if let image = photo ?? UIImage(data: record.thumbnail) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: max(160, proxy.size.height - (compact ? 345 : 416)))
                                .accessibilityHidden(true)
                        }
                        if failed {
                            Button { retry += 1 } label: { RoundGlyph(name: "arrow.clockwise", diameter: 44) }
                                .accessibilityLabel("重试")
                                .padding(8)
                        }
                    }
                    StreetValue(car: record.car)
                    VehicleCard(car: record.car, compact: compact)
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .navigationTitle(record.date.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: retry) {
            guard !sample, photo == nil else { return }
            failed = false
            do {
                let data = try await ScanAPI.photo(id: record.id)
                try Task.checkCancellation()
                guard let image = UIImage(data: data) else { throw ScanProblem.image }
                photo = image
            } catch {
                guard !Task.isCancelled else { return }
                if let problem = error as? ScanProblem, [.login, .forbidden, .keychain].contains(problem) {
                    accountError(problem)
                } else {
                    failed = true
                }
            }
        }
    }
}
