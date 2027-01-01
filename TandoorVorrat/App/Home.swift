import SwiftUI

extension Color {
    static let pine = Color(red: 0.02, green: 0.48, blue: 0.42)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let canvas = Color(uiColor: .systemGroupedBackground)
}

@main struct VorratApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Home().environmentObject(store)
                .tint(.pine)
                .onChange(of: phase, initial: true) { _, value in
                    if value == .active { store.foreground() }
                    if value == .background { store.pause() }
                }
        }
    }
}

struct Home: View {
    @EnvironmentObject var store: Store
    @State private var address = UserDefaults.standard.string(forKey: "origin") ?? ""
    @State private var settings = false
    var body: some View {
        Group {
            if store.user == nil {
                VStack(alignment: .leading, spacing: 22) {
                    Spacer()
                    Image(systemName: "barcode.viewfinder").font(.system(size: 66)).foregroundStyle(Color.pine)
                    Text("Tandoor-Vorrat").font(.largeTitle.bold())
                    Text("Scannen, einlagern und den Bestand im Blick behalten.").font(.title3).foregroundStyle(.secondary)
                    TextField("HTTPS-Adresse des Vorratsdienstes", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding().background(Color.surface, in: RoundedRectangle(cornerRadius: 16))
                    Button { Task { await store.signIn(address) } } label: {
                        Label(store.signingIn ? "Anmeldung läuft …" : "Mit Authentik anmelden", systemImage: "lock.open")
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                    }.buttonStyle(.borderedProminent).disabled(address.isEmpty || store.signingIn)
                    if !store.banner.isEmpty { Text(store.banner).foregroundStyle(.orange) }
                    Spacer()
                }.padding(26).background(Color.canvas)
            } else {
                TabView(selection: $store.tab) {
                    ScannerScreen(settings: $settings).tabItem { Label("Scannen", systemImage: "barcode.viewfinder") }.tag(0)
                    StockScreen(settings: $settings).tabItem { Label("Vorräte", systemImage: "cabinet.fill") }.tag(1)
                }
                .safeAreaInset(edge: .top) {
                    if !store.banner.isEmpty {
                        Button { store.banner = "" } label: {
                            Label(store.banner, systemImage: "xmark.circle").font(.footnote.weight(.medium))
                                .foregroundStyle(.primary).padding(10).frame(maxWidth: .infinity).background(.orange.opacity(0.18))
                        }
                    }
                }
                .sheet(isPresented: $settings) { Configuration(value: store.config) }
            }
        }
    }
}

struct Configuration: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var value: Preferences
    @State private var problem = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("Vorratsdienst") {
                    Text(UserDefaults.standard.string(forKey: "origin") ?? "").font(.footnote)
                    LabeledContent("Angemeldet", value: store.user?.username ?? "")
                    Button("Abmelden und Server wechseln", role: .destructive) { dismiss(); store.logout() }
                }
                Section {
                    Picker("Fototaste", selection: $value.mode) {
                        Text("Manuell").tag("off")
                        Text("Nur Text").tag("text")
                        Text("Bild").tag("image")
                    }.pickerStyle(.segmented)
                    if value.mode != "off" {
                        TextField("HTTPS-API-Basis mit /v1", text: $value.endpoint).keyboardType(.URL)
                            .onChange(of: value.endpoint) { _, _ in value.key = "" }
                        TextField("Modell", text: $value.model)
                        SecureField("API-Schlüssel", text: $value.key)
                    }
                } header: { Text("Produkterkennung") } footer: {
                    Text(value.mode == "text" ? "Apple Vision liest das Etikett. Nur der erkannte Text und gegebenenfalls die EAN gehen an Chat Completions." :
                            value.mode == "image" ? "Das einzelne Foto geht ohne Kamerametadaten an die Responses API." : "Die Bezeichnung von Hand eintragen. Keine Bildübertragung.")
                }
                Section {
                    Toggle("KI-Websuche für unbekannte EANs", isOn: $value.web)
                    if value.web {
                        TextField("HTTPS-API-Basis mit /v1", text: $value.searchEndpoint).keyboardType(.URL)
                            .onChange(of: value.searchEndpoint) { _, _ in value.searchKey = "" }
                        TextField("Suchmodell", text: $value.searchModel)
                        SecureField("API-Schlüssel für Websuche", text: $value.searchKey)
                    }
                } footer: {
                    Text("Nur die EAN geht an die Responses API mit Websuche. Die Schlüssel bleiben im Schlüsselbund dieses iPhones. Anfragen können Kosten verursachen.")
                }
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                Button("Lokale KI-Einstellungen löschen", role: .destructive) {
                    value = Preferences()
                    do { try store.save(value); dismiss() } catch { problem = error.localizedDescription }
                }
                Section("Info") {
                    Text("Ver. " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .navigationTitle("Einstellungen").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        do { try store.save(value); dismiss() } catch { problem = error.localizedDescription }
                    }.disabled((value.web && (value.searchKey.isEmpty || value.searchModel.isEmpty)) ||
                               (value.mode != "off" && (value.key.isEmpty || value.model.isEmpty)))
                }
            }
        }
    }
}

struct Gear: View {
    @Binding var settings: Bool
    var body: some View {
        Button { settings = true } label: { Image(systemName: "gearshape").frame(width: 38, height: 38) }
            .accessibilityLabel("Einstellungen")
    }
}
