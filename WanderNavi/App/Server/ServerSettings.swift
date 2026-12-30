import AuthenticationServices
import SwiftUI

struct ServerSettings: View {
    @Environment(\.webAuthenticationSession) private var browser
    @ObservedObject var server: WanderServer
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    private var current: Bool {
        guard let config = server.config else { return false }
        return (try? ServerConfiguration(origin: address)) == config
    }

    var body: some View {
        Form {
            Section {
                TextField("WanderNavi-Adresse", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .accessibilityLabel("WanderNavi-Adresse")
                Button(current ? "Verbindung prüfen" : "Speichern und verbinden") {
                    perform {
                        try await server.configure(try ServerConfiguration(origin: address))
                    }
                }
                .wanderPrimaryButton()
                .disabled(address.isEmpty || server.userID != nil && !current)
            } header: {
                Label("Server", systemImage: "network")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Gib die Hauptadresse deiner WanderNavi-Web-App ein. Die App erkennt die Anmeldemethode automatisch.")
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text("Ver. \(version)").font(.caption2).foregroundStyle(WanderTheme.mutedText)
                    }
                }
                .foregroundStyle(WanderTheme.secondaryText)
            }
            .wanderRow()
            if busy { ProgressView("Bitte warten …").wanderRow() }
            if let error {
                Section { Text(error).foregroundStyle(WanderTheme.error) }.wanderRow()
            }
            if current, let session = server.session {
                Section {
                    LabeledContent("Anmeldung", value: session.auth == .oidc ? "Authentik" : "Lokal")
                    if let name = server.userName {
                        LabeledContent("Konto", value: name)
                    } else if session.auth == .oidc {
                        if session.appLogin == true {
                            Button("Mit Authentik anmelden") {
                                perform { try await server.loginWithAuthentik(using: authenticate) }
                            }
                            .wanderPrimaryButton()
                        } else {
                            Text("Der Server unterstützt die App-Anmeldung noch nicht. Bitte aktualisiere den WanderNavi-Server.")
                                .foregroundStyle(WanderTheme.warning)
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
                        .wanderPrimaryButton()
                        .disabled(password.isEmpty || username.isEmpty)
                    }
                    if server.signedIn || session.publicRead == true {
                        LabeledContent("Geladene Touren", value: String(server.tours.count))
                    }
                } header: {
                    Label("Verbunden", systemImage: "checkmark.circle")
                }
                .wanderRow()
                if let url = server.origin {
                    Link("Web-App öffnen", destination: url).wanderRow()
                }
            }
            if server.userID != nil {
                Section {
                    Button("Abmelden", role: .destructive) {
                        perform { try await server.logout() }
                    }
                } footer: {
                    Text("Nach der Abmeldung sind gespeicherte Touren erst wieder mit demselben Konto sichtbar. Melde dich ab, um den Server zu wechseln.")
                        .foregroundStyle(WanderTheme.secondaryText)
                }
                .wanderRow()
            }
        }
        .wanderList()
        .navigationTitle("Server & Konto")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .onChange(of: address) { _, _ in
            username = ""
            password = ""
            error = nil
        }
        .onAppear { address = server.origin?.absoluteString ?? "" }
    }

    private func authenticate(_ url: URL) async throws -> URL {
        if #available(iOS 17.4, *) {
            return try await browser.authenticate(using: url, callback: .customScheme(AppLoginAttempt.scheme),
                                                  preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
        }
        return try await browser.authenticate(using: url, callbackURLScheme: AppLoginAttempt.scheme,
                                              preferredBrowserSession: .ephemeral)
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch is CancellationError { return }
            catch let failure as ASWebAuthenticationSessionError where failure.code == .canceledLogin { return }
            catch { self.error = error.localizedDescription }
        }
    }
}
