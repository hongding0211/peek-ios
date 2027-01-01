import SwiftUI

struct SignIn: View {
    let finished: () -> Void
    @State private var address = ""
    @State private var key = ""
    @State private var connecting = false
    @State private var issue: ScanProblem?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("服务器地址", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("访问密钥", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("连接你信任的服务。拍摄的图片将发给该服务进行分析。")
                }
                .disabled(connecting)
                Section {
                    Button {
                        issue = nil
                        connecting = true
                    } label: {
                        ZStack {
                            Text("连接").opacity(connecting ? 0 : 1)
                            if connecting { ProgressView().tint(.gray) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(connecting || address.isEmpty || key.isEmpty)
                } footer: {
                    if let issue {
                        Text(LocalizedStringKey(issue == .login ? "检查服务器地址和访问密钥" : issue.message))
                    }
                }
            }
            .navigationTitle("连接服务器")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDragIndicator(.visible)
        .task(id: connecting) {
            guard connecting else { return }
            defer { connecting = false }
            guard let config = Credentials(address: address, key: key) else {
                issue = .login
                return
            }
            do {
                try await ScanAPI.connect(config)
                finished()
            } catch {
                guard !Task.isCancelled else { return }
                issue = error as? ScanProblem ?? .unavailable
            }
        }
    }
}
