import SwiftUI
import WebKit

struct ServerSettings: View {
    @ObservedObject var server: WanderServer
    @State private var address = ""
    @State private var provider = ""
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var loginPresented = false
    @State private var error: String?

    private var current: Bool {
        guard let config = server.config else { return false }
        return (try? ServerConfiguration(origin: address, authentik: provider)) == config
    }

    var body: some View {
        Form {
            Section {
                domain("WanderNavi", text: $address)
                domain("Authentik", text: $provider)
                Button(current ? "Verbindung prüfen" : "Speichern und verbinden") {
                    perform {
                        let config = try ServerConfiguration(origin: address, authentik: provider)
                        try await server.configure(config)
                    }
                }
                .disabled(address.isEmpty || server.userID != nil && !current)
            } header: {
                Label("Server", systemImage: "network")
            } footer: {
                Text("Trage die HTTPS-Domain deiner Web-App ein. Für die Anmeldung mit Authentik gib zusätzlich dessen Domain an. Verwende nur vertrauenswürdige Server.")
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("Ver. \(version)").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if busy { ProgressView("Verbinden …") }
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
            if current, let session = server.session {
                Section {
                    LabeledContent("Anmeldung", value: session.auth == .oidc ? "Authentik" : "Lokal")
                    if let name = server.userName {
                        LabeledContent("Konto", value: name)
                    } else if session.auth == .oidc {
                        Button("Mit Authentik anmelden") {
                            error = nil
                            loginPresented = true
                        }
                        .disabled(server.config?.authentik == nil)
                        if server.config?.authentik == nil {
                            Text("Bitte ergänze die Authentik-Domain und speichere sie.").font(.footnote)
                        }
                    } else {
                        TextField("Benutzername", text: $username)
                            .textContentType(.username)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        SecureField("Passwort", text: $password).textContentType(.password)
                        Button("Anmelden") {
                            let entered = password
                            password = ""
                            perform { try await server.login(username: username, password: entered) }
                        }
                        .disabled(password.isEmpty || username.isEmpty)
                    }
                    if server.signedIn || session.publicRead == true {
                        LabeledContent("Geladene Touren", value: String(server.tours.count))
                    }
                } header: {
                    Label("Verbunden", systemImage: "checkmark.circle")
                }
                if let url = server.origin {
                    Link("Web-App öffnen", destination: url)
                }
            }
            if server.userID != nil {
                Section {
                    Button("Abmelden", role: .destructive) {
                        perform { try await server.logout() }
                    }
                } footer: {
                    Text("Nach der Abmeldung sind gespeicherte Touren erst wieder mit demselben Konto sichtbar. Melde dich ab, um den Server zu wechseln.")
                }
            }
        }
        .navigationTitle("Server & Konto")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .onChange(of: address) { _, _ in
            username = ""
            password = ""
        }
        .onAppear {
            address = server.origin?.absoluteString ?? ""
            provider = server.config?.authentik?.absoluteString ?? ""
        }
        .sheet(isPresented: $loginPresented) {
            if let config = server.config {
                NavigationStack {
                    AuthentikView(config: config) { result in
                        loginPresented = false
                        perform { try await server.login(cookie: result.get(), from: config) }
                    }
                    .navigationTitle(config.authentik?.host ?? "Authentik")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Abbrechen") { loginPresented = false }
                        }
                    }
                }
            }
        }
    }

    private func domain(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField("HTTPS-Domain", text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityLabel(label)
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch { self.error = error.localizedDescription }
        }
    }
}

// The existing confidential Django client handles PKCE, state, code exchange and group checks.
// It redirects back to "/" and has no custom URL scheme. Intercept that response before the
// PWA consumes loginError. Authenticate the imported cookie independently via /api/session.
private struct AuthentikView: UIViewRepresentable {
    let config: ServerConfiguration
    let finish: @MainActor (Result<HTTPCookie, Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeUIView(context: Context) -> WKWebView {
        let options = WKWebViewConfiguration()
        options.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: options)
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: config.origin.appendingPathComponent("auth/login/")))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.completed = true
        web.navigationDelegate = nil
        web.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let owner: AuthentikView
        var completed = false

        init(owner: AuthentikView) { self.owner = owner }

        private func finish(_ result: Result<HTTPCookie, Error>) {
            guard !completed else { return }
            completed = true
            owner.finish(result)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, action.targetFrame != nil,
                  owner.config.destination(url) != .reject else {
                if action.targetFrame?.isMainFrame == true { finish(.failure(WanderError.redirect)) }
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
            guard let url = webView.url, owner.config.destination(url) == .reject else { return }
            finish(.failure(WanderError.redirect))
            webView.stopLoading()
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard let url = response.response.url else {
                finish(.failure(WanderError.redirect))
                return .cancel
            }
            switch owner.config.destination(url) {
            case .reject:
                if response.isForMainFrame { finish(.failure(WanderError.redirect)) }
                return .cancel
            case .allow:
                return .allow
            case .complete:
                guard response.isForMainFrame else { return .cancel }
                let store = webView.configuration.websiteDataStore.httpCookieStore
                let cookies = await store.allCookies()
                if let cookie = owner.config.djangoCookie(in: cookies) { finish(.success(cookie)) }
                else { finish(.failure(WanderError.authentication)) }
                return .cancel
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { finish(.failure(error)) }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { finish(.failure(error)) }
        }
    }
}
