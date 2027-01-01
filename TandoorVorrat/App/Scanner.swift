import SwiftUI

struct ScannerScreen: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) var phase
    @StateObject private var camera = Camera()
    @Binding var settings: Bool
    @State private var mhd = false
    @State private var selection: Pack?
    @State private var remove: [Pack] = []
    @State private var visible = false

    private var ready: Bool {
        visible && store.tab == 0 && !settings && phase == .active && selection == nil && remove.isEmpty && store.location > 0
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                Menu {
                    ForEach(store.journal.stock.locations) { place in
                        Button(place.name) { store.location = place.id }
                    }
                } label: {
                    HStack {
                        Image(systemName: "cabinet.fill").foregroundStyle(Color.pine)
                        Text(store.location == 0 ? "Orte laden …" : store.journal.stock.place(store.location))
                            .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                        Image(systemName: "chevron.down").font(.caption)
                    }.foregroundStyle(.primary)
                }
                Spacer()
                if store.direction == "add" {
                    Button { mhd.toggle() } label: {
                        Label("MHD", systemImage: "calendar").font(.subheadline.bold()).padding(8)
                            .foregroundStyle(mhd ? .white : Color.pine)
                            .background(mhd ? Color.pine : Color.pine.opacity(0.12), in: Capsule())
                    }.accessibilityValue(mhd ? "Ein" : "Aus")
                }
                Gear(settings: $settings)
            }.padding(.horizontal, 16)
            Picker("Buchungsrichtung", selection: $store.direction) {
                Text("Einlagern").tag("add")
                Text("Entnehmen").tag("remove")
            }.pickerStyle(.segmented).padding(.horizontal, 16)
            GeometryReader { geo in
                VStack(spacing: 10) {
                    finder.frame(height: max(175, geo.size.height * 0.45))
                    QueueSummary()
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            if store.journal.groups.isEmpty {
                                ContentUnavailableView("Bereit zum Scannen", systemImage: "barcode",
                                    description: Text("EAN in den Rahmen halten. Für Artikel ohne Code die Fototaste nutzen."))
                            }
                            ForEach(store.journal.groups, id: \.first?.group) { group in
                                if let first = group.first {
                                    PackRow(group: group, row: first, open: { selection = first },
                                            minus: {
                                        let dates = Set(group.map { $0.job?.expires ?? $0.localDate ?? "" })
                                        if dates.count > 1 { selection = first } else { store.cancel(first) }
                                    }, remove: { remove = group })
                                }
                            }
                        }.padding(.bottom, 14)
                    }
                }
            }.padding(.horizontal, 16)
        }
        .background(Color.canvas)
        .onAppear {
            camera.onScan = { code in
                guard store.pendingPhoto == nil, store.user != nil, store.tab == 0 else { return }
                store.scan(code)
            }
            camera.onDate = { id, iso in
                if let iso { store.date(id, iso) }
                else { store.dateHint = id; store.notice("Datum unklar · erneut tippen") }
            }
            visible = true
        }
        .onDisappear { visible = false; camera.visible(false) }
        .onChange(of: ready, initial: true) { _, value in camera.visible(value) }
        .sheet(item: $selection) { item in PackSheet(group: item.group) }
        .confirmationDialog("Alle \(remove.count) Packungen dieser Zeile zurücknehmen?", isPresented: Binding(
            get: { !remove.isEmpty }, set: { if !$0 { remove = [] } }), titleVisibility: .visible) {
                Button("Zeile entfernen", role: .destructive) { remove.forEach { store.cancel($0) } }
                Button("Abbrechen", role: .cancel) {}
            }
    }

    private var finder: some View {
        ZStack {
            CameraView(camera: camera)
                .onTapGesture { location in
                    if mhd && store.direction == "add", let id = store.target { camera.read(location, for: id) }
                }
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 16)
                    .stroke(store.flash.isEmpty ? (camera.held ? Color.orange : Color.white.opacity(0.87)) : Color.blue, lineWidth: 3)
                    .frame(width: geo.size.width * 0.78, height: geo.size.height * 0.46)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                if let point = camera.point {
                    RoundedRectangle(cornerRadius: 6).stroke(.yellow, lineWidth: 2)
                        .frame(width: 145, height: 44).position(point)
                }
            }.allowsHitTesting(false)
            VStack {
                if !camera.warning.isEmpty {
                    Link(camera.warning, destination: URL(string: UIApplication.openSettingsURLString)!)
                        .foregroundStyle(.white).font(.caption)
                } else {
                    Label(store.flash.isEmpty ? (camera.held ? "Erfasst · Code aus dem Bild nehmen" : "EAN in den Rahmen") : store.flash,
                          systemImage: !store.flash.isEmpty ? "checkmark.circle.fill" : (camera.held ? "lock.fill" : "barcode"))
                        .font(.subheadline.bold()).foregroundStyle(.white).padding(8)
                        .background(store.flash.isEmpty ? Color.black.opacity(0.6) : Color.blue, in: Capsule())
                        .allowsHitTesting(false)
                }
                Spacer()
                HStack {
                    if store.pendingPhoto != nil {
                        Button("Etikett · Abbrechen") { store.pendingPhoto = nil }
                    } else if mhd && store.direction == "add" {
                        Text(dateTarget).font(.caption.bold()).lineLimit(2)
                    } else {
                        Text(store.direction == "add" ? "↓ Einlagern" : "↑ Entnehmen").font(.caption.bold())
                    }
                    Spacer()
                    Button {
                        let item = store.pendingPhoto
                        let pack = item.flatMap { store.pack($0) }
                        let place = pack?.location ?? store.location
                        let action = pack?.direction ?? store.direction
                        let owner = store.user?.subject
                        camera.photo { data in
                            guard store.user?.subject == owner else { return }
                            if let data { store.photo(data, item: item, place: place, action: action) }
                            else { store.notice("Foto nicht verfügbar") }
                        }
                    } label: {
                        Label(store.config.mode == "text" ? "Text" : store.config.mode == "image" ? "Foto" : "Manuell", systemImage: "camera.fill")
                            .font(.subheadline.bold()).padding(12).background(.white, in: Capsule()).foregroundStyle(.black)
                    }.disabled(camera.taking || !ready)
                }.foregroundStyle(.white).padding(.leading, 10)
                    .background(.black.opacity(0.55), in: Capsule())
            }.padding(10)
        }.clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private var dateTarget: String {
        guard let id = store.target, let row = store.pack(id),
              let group = store.journal.groups.first(where: { $0.first?.group == row.group }) else { return "MHD · zuerst EAN scannen" }
        return "\(row.title) · Packung \(group.count)\nAuf Datum tippen"
    }
}

struct QueueSummary: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let all = store.journal.packs.filter(\.active)
        let done = all.filter { $0.job?.booked == true && !$0.reviewing }.count
        let review = all.filter(\.reviewing).count
        HStack {
            Label("\(done)/\(all.count) gebucht", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
            Spacer()
            if !store.online {
                Button { store.resume() } label: { Label("Offline", systemImage: "wifi.slash").foregroundStyle(.orange) }
            }
            else if all.count > done + review { ProgressView().controlSize(.small); Text("\(all.count - done - review) aktiv") }
            if review > 0 { Label("\(review) prüfen", systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
        }.font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
    }
}

struct PackRow: View {
    @EnvironmentObject var store: Store
    let group: [Pack]
    let row: Pack
    let open, minus, remove: () -> Void
    var body: some View {
        let count = group.filter { $0.job?.booked == true }.count
        let review = group.contains(where: \.reviewing)
        let busy = group.contains { store.queued($0.id) || $0.lookup != nil }
        let done = count == group.count && !busy && !review && !group.contains(where: \.cancelling)
        VStack(alignment: .leading, spacing: 8) {
            Button(action: open) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.title.isEmpty ? "Bezeichnung ergänzen" : row.title).font(.headline).lineLimit(1)
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack {
                Button(action: open) {
                    Label(status(done, review, count), systemImage: done ? "checkmark.circle.fill" : review ? "exclamationmark.triangle.fill" : "clock")
                        .foregroundStyle(done ? Color.pine : review ? Color.orange : Color.blue)
                        .font(.caption.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.78)
                }
                Spacer(minLength: 3)
                HStack(spacing: 0) {
                    Button(action: minus) { Image(systemName: "minus").frame(width: 39, height: 40) }
                        .accessibilityLabel("Letzte Packung zurücknehmen")
                    Text("\(group.count)×").font(.headline.monospacedDigit())
                    Button { store.plus(row) } label: { Image(systemName: "plus").frame(width: 39, height: 40) }
                        .accessibilityLabel("Eine weitere Packung")
                }.background(Color.pine.opacity(0.1), in: Capsule())
                Button(role: .destructive, action: remove) { Image(systemName: "trash").frame(width: 32, height: 40) }
                    .accessibilityLabel("Zeile entfernen")
            }
        }.padding(.horizontal, 14).padding(.vertical, 11).background(Color.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var subtitle: String {
        let source = row.sourceURL != nil ? "Websuche" : row.photoMode == "text" ? "Etikett" : row.job?.provider ?? "Lokal"
        let size = [row.draft?.package_amount ?? row.job?.package_amount, row.draft?.package_unit ?? row.job?.package_unit].compactMap { $0 }.joined(separator: " ")
        let date = (row.job?.expires ?? row.localDate).map { " · MHD " + ShelfDate.show($0) } ?? ""
        return (row.incoming ? "↓ " : "↑ ") + store.journal.stock.place(row.location) + " · " + source + (size.isEmpty ? "" : " · " + size) + date
    }

    private func status(_ done: Bool, _ review: Bool, _ count: Int) -> String {
        if group.contains(where: { $0.job?.status == "uncertain" }) { return "Buchung prüfen" }
        if group.contains(where: { $0.cancelling }) { return "Wird entfernt" }
        if group.contains(where: { store.dateHint == $0.id }) { return "MHD unklar" }
        if group.contains(where: { store.queued($0.id) }) { return store.online ? "Wird gespeichert" : "Offline · gespeichert" }
        if row.lookup != nil { return !store.online ? "Offline · gespeichert" : row.photoMode == nil ? "KI-Websuche" : "Foto wird gelesen" }
        if group.contains(where: { $0.job?.status == "failed" && $0.job?.booked == false }) { return "Nicht gebucht" }
        if group.contains(where: { $0.job?.status == "failed" }) { return "Änderung prüfen" }
        if review { return "Prüfen · bestätigen" }
        if done { return "\(count)× " + (row.incoming ? "eingelagert" : "entnommen") }
        if group.count > 1 { return "\(count) von \(group.count) gebucht" }
        return row.job?.message?.isEmpty == false ? row.job!.message! : "Produktsuche"
    }
}
