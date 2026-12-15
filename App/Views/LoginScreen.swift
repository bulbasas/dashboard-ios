import SwiftUI

struct LoginScreen: View {
    @Environment(AppModel.self) private var model
    @State private var server = ""
    @State private var password = ""
    @State private var busy = false
    @State private var problem: String?
    /// Drafts of another server that this sign-in would delete.
    @State private var unsent = 0
    @State private var asking = false
    @State private var way = Way.password
    @FocusState private var focus: Field?

    private enum Field { case server, password }
    private enum Way { case password, google }

    var body: some View {
        ZStack {
            Theme.gradient.ignoresSafeArea()
            VStack(spacing: 20) {
                Spacer()
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.white)
                    .accessibilityHidden(true)
                Text("Mano diena")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                VStack(spacing: 0) {
                    TextField("Serverio adresas", text: $server)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focus, equals: .server)
                        .onSubmit { focus = .password }
                        .padding(.vertical, 14)
                    Divider()
                    SecureField("Slaptažodis", text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($focus, equals: .password)
                        .onSubmit { start(.password) }
                        .padding(.vertical, 14)
                }
                .padding(.horizontal, 18)
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
                if let problem {
                    Text(problem)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                }
                Button {
                    start(.password)
                } label: {
                    Group {
                        if busy { ProgressView() } else { Text("Prisijungti").fontWeight(.semibold) }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(busy || server.isEmpty || password.isEmpty)
                Button {
                    start(.google)
                } label: {
                    Label("Prisijungti su Google", systemImage: "person.crop.circle.badge.checkmark")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .disabled(busy || server.isEmpty)
                Spacer()
                Spacer()
            }
            .padding(.horizontal, 28)
        }
        .onAppear {
            server = model.lastServer
            focus = server.isEmpty ? .server : .password
        }
        .alert("Kitas serveris", isPresented: $asking) {
            Button("Prisijungti ir ištrinti", role: .destructive) { go() }
            Button("Atšaukti", role: .cancel) {}
        } message: {
            Text("Yra neišsiųstų juodraščių: \(unsent). Jie rašyti kitam serveriui ir prisijungus bus ištrinti.")
        }
    }

    /// Asks first when the sign-in would delete what was typed for another server.
    private func start(_ way: Way) {
        guard !busy, !server.isEmpty, way == .google || !password.isEmpty else { return }
        self.way = way
        unsent = model.draftsLost(at: server)
        if unsent > 0 { asking = true } else { go() }
    }

    private func go() {
        Task {
            switch way {
            case .password: await signIn()
            case .google: await google()
            }
        }
    }

    private func google() async {
        guard !busy, !server.isEmpty else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            _ = try await model.signInWithGoogle(server: server)
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko prisijungti"
        }
    }

    private func signIn() async {
        guard !busy, !server.isEmpty, !password.isEmpty else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            try await model.signIn(server: server, password: password)
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Nepavyko prisijungti"
        }
    }
}
