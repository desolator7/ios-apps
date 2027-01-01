import SwiftUI

struct ScannerScreen: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) var phase
    @StateObject private var camera = Camera()
    @AppStorage("scannerTorchLevel") private var lightLevel = 0.5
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
                        Label(mhd ? "MHD an" : "MHD aus", systemImage: "calendar").font(.footnote.bold()).padding(8)
                            .lineLimit(1).minimumScaleFactor(0.85)
                            .foregroundStyle(mhd ? .white : Color.pine)
                            .background(mhd ? Color.pine : Color.pine.opacity(0.12), in: Capsule())
                    }.frame(minHeight: 44).accessibilityLabel("MHD lesen").accessibilityValue(mhd ? "Ein" : "Aus")
                }
                Gear(settings: $settings)
            }.padding(.horizontal, 16)
            HStack(spacing: 0) {
                mode("add", "Einlagern", "arrow.down.to.line")
                mode("remove", "Entnehmen", "arrow.up.to.line")
            }.padding(3).background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 15))
                .padding(.horizontal, 16)
            GeometryReader { geo in
                let groups = store.journal.groups
                let current = groups.first?.first
                let pinned = current != nil && current?.group == store.journal.currentGroup
                    && current?.location == store.location && current?.direction == store.direction
                VStack(spacing: 0) {
                    QueueSummary().padding(.horizontal, 16).padding(.vertical, 6)
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            if groups.isEmpty {
                                ContentUnavailableView("Bereit zum Scannen", systemImage: "barcode",
                                    description: Text("EAN in den Rahmen halten. Für Artikel ohne Code die Fototaste nutzen."))
                            }
                            ForEach(groups.dropFirst(pinned ? 1 : 0), id: \.first?.group) { group in
                                if let row = group.first { packRow(group, row: row, pinned: false) }
                            }
                        }.padding(.horizontal, 14).padding(.bottom, 10)
                    }
                    if pinned, let group = groups.first, let row = current {
                        packRow(group, row: row, pinned: true)
                    }
                    finder.frame(height: max(175, geo.size.height * 0.48))
                }
            }
        }
        .background(Color.canvas)
        .onAppear {
            camera.onScan = { code in
                guard store.pendingPhoto == nil, store.user != nil, store.tab == 0 else { return }
                store.scan(code)
            }
            camera.onDate = { id, iso in
                guard store.target == id, store.direction == "add", mhd else { return }
                if let iso { store.date(id, iso) }
                else { store.dateHint = id; store.notice("Datum unklar · erneut tippen") }
            }
            visible = true
        }
        .onDisappear { visible = false; camera.visible(false) }
        .onChange(of: ready, initial: true) { _, value in camera.visible(value) }
        .sheet(item: $selection) { item in PackSheet(group: item.group) }
        .confirmationDialog(remove.count == 1 ? "Diese Packung zurücknehmen?" : "Alle \(remove.count) Packungen dieser Zeile zurücknehmen?", isPresented: Binding(
            get: { !remove.isEmpty }, set: { if !$0 { remove = [] } }), titleVisibility: .visible) {
                Button("Zurücknehmen", role: .destructive) { remove.forEach { store.cancel($0) } }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text(remove.first?.title ?? "")
            }
    }

    private func mode(_ value: String, _ name: String, _ icon: String) -> some View {
        let selected = store.direction == value
        return Button {
            if !selected { store.direction = value }
        } label: {
            Label(name, systemImage: icon).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .background(selected ? Color.pine : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func packRow(_ group: [Pack], row: Pack, pinned: Bool) -> some View {
        PackRow(group: group, row: row, pinned: pinned, open: { selection = row },
            minus: {
                if Set(group.map(\.expiry)).count > 1 { selection = row }
                else if group.count == 1 { remove = group }
                else { store.cancel(row) }
            }, remove: { remove = group })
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
            VStack(spacing: 4) {
                cameraStatus
                Spacer(minLength: 0)
                cameraActions
            }.padding(.horizontal, 14).padding(.top, 9).padding(.bottom, 15)
        }.clipped()
    }

    private var cameraStatus: some View {
        HStack(spacing: 6) {
            if !camera.warning.isEmpty {
                Link(camera.warning, destination: URL(string: UIApplication.openSettingsURLString)!)
                    .font(.caption).foregroundStyle(.white)
            } else if !store.flash.isEmpty {
                Label(store.flash, systemImage: "info.circle.fill")
                    .font(.subheadline.bold()).lineLimit(2).minimumScaleFactor(0.8)
                    .foregroundStyle(.white).padding(9).background(Color.blue, in: Capsule())
                    .allowsHitTesting(false)
            } else if camera.lightError {
                Label("Licht nicht verfügbar", systemImage: "exclamationmark.triangle")
                    .font(.caption.bold()).foregroundStyle(.white).padding(8)
                    .background(.black.opacity(0.72), in: Capsule())
            } else {
                Label(camera.held ? "Schon erfasst" : "Scanbereit",
                      systemImage: camera.held ? "lock.fill" : "barcode")
                    .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.76)
                    .foregroundStyle(.white).padding(9).background(.black.opacity(0.67), in: Capsule())
                    .allowsHitTesting(false)
            }
            Spacer(minLength: 0)
            if camera.torchOn {
                HStack(spacing: 6) {
                    Image(systemName: "sun.max.fill").foregroundStyle(.yellow)
                    Slider(value: $lightLevel, in: 0.1...1, step: 0.05)
                        .tint(.yellow).frame(minWidth: 75, maxWidth: 105, minHeight: 44)
                        .accessibilityLabel("LED-Helligkeit")
                        .accessibilityValue(lightLevel.formatted(.percent.precision(.fractionLength(0))))
                        .onChange(of: lightLevel) { _, value in camera.adjustLight(value) }
                    Text(lightLevel, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().frame(minWidth: 39)
                }.font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 10)
                    .background(.black.opacity(0.72), in: Capsule())
            }
        }.frame(minHeight: 44, alignment: .top)
    }

    private var cameraActions: some View {
        HStack(spacing: 6) {
            Group {
                if store.pendingPhoto != nil {
                    Button("Abbrechen") { store.pendingPhoto = nil }
                        .accessibilityLabel("Etikettaufnahme abbrechen")
                } else if mhd && store.direction == "add" {
                    Label(dateTarget, systemImage: "text.viewfinder")
                } else {
                    Label(store.direction == "add" ? "Einlagern" : "Entnehmen",
                          systemImage: store.direction == "add" ? "arrow.down.to.line" : "arrow.up.to.line")
                }
            }.font(.caption.bold()).foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.78).padding(.horizontal, 10)
                .frame(minHeight: 44).background(.black.opacity(0.65), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: takePhoto) {
                Image(systemName: "camera.fill").font(.title2).foregroundStyle(.black)
                    .frame(width: 52, height: 52).background(.white, in: Circle())
                    .overlay(Circle().stroke(.black.opacity(0.55), lineWidth: 2))
                    .overlay(Circle().inset(by: -3).stroke(.white, lineWidth: 2))
            }.disabled(camera.taking || !ready)
                .accessibilityLabel(store.config.mode == "text" ? "Etikett lesen" :
                    store.config.mode == "image" ? "Foto aufnehmen" : "Manuell erfassen")
            Button { camera.toggleLight(level: lightLevel) } label: {
                Label(camera.torchOn ? "An" : "Licht",
                      systemImage: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                    .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(camera.torchOn ? Color.black : Color.white)
                    .padding(.horizontal, 13).frame(minWidth: 82, minHeight: 46)
                    .background(camera.torchOn ? Color.yellow : Color.black.opacity(0.68), in: Capsule())
            }
            .disabled(!ready || !camera.torchAvailable)
            .opacity(camera.torchAvailable ? 1 : 0.55)
            .accessibilityLabel("Kamera-LED")
            .accessibilityValue(!camera.torchAvailable ? "Nicht verfügbar" : camera.torchOn ? "Ein" : "Aus")
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func takePhoto() {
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
    }

    private var dateTarget: String {
        guard let id = store.target, let row = store.pack(id),
              let group = store.journal.groups.first(where: { $0.first?.group == row.group }) else { return "Zuerst EAN\nscannen" }
        return "Packung \(group.count)\nMHD antippen"
    }
}

struct QueueSummary: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let all = store.journal.packs.filter(\.active)
        let done = all.filter { $0.job?.booked == true && !$0.reviewing && !$0.cancelling && $0.pendingDate == nil }.count
        let review = all.filter(\.reviewing).count
        HStack {
            if all.count == done && store.online { Text("Letzte Artikel").font(.headline) }
            Spacer()
            Label("\(done)/\(all.count) gebucht", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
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
    let pinned: Bool
    let open, minus, remove: () -> Void
    private var title: String {
        if row.title.isEmpty { return "Bezeichnung ergänzen" }
        if let code = row.barcode, row.title == code, let resolved = group.first(where: { $0.job?.name != nil }) {
            return resolved.job?.name ?? code
        }
        return row.title
    }

    var body: some View {
        let count = group.filter { $0.job?.booked == true }.count
        let review = group.contains(where: \.reviewing) || group.contains { store.dateHint == $0.id }
        let busy = group.contains { store.queued($0.id) || $0.lookup != nil || $0.pendingDate != nil }
        let done = count == group.count && !busy && !review && !group.contains(where: \.cancelling)
        let state = status(done, review, count)
        let color = done ? Color.pine : review ? Color.orange : Color.blue
        let icon = done ? "checkmark.circle.fill" : review ? "exclamationmark.triangle.fill" : "clock"
        if pinned {
            VStack(spacing: 6) {
                Button(action: open) {
                    HStack(spacing: 9) {
                        Image(systemName: row.barcode == nil ? "camera" : "barcode")
                            .font(.title3).foregroundStyle(Color.pine)
                            .frame(width: 36, height: 36).background(Color.surface, in: RoundedRectangle(cornerRadius: 11))
                        Text(title).font(.headline).lineLimit(2).minimumScaleFactor(0.82)
                            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Label(state, systemImage: icon)
                            .font(.caption.bold()).lineLimit(2).minimumScaleFactor(0.8)
                            .foregroundStyle(color).frame(maxWidth: 122, alignment: .trailing)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Letzten Scan und Packungen öffnen")
                HStack(spacing: 6) {
                    Button(action: open) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.incoming ? "MHD" : "Entnahme").font(.caption2.bold()).foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                Image(systemName: row.incoming ? "calendar" : "cabinet")
                                Text(row.incoming ? (row.expiry.map { ShelfDate.show($0) } ?? "Hinzufügen") : store.journal.stock.place(row.location))
                                Image(systemName: "chevron.right").font(.caption2)
                            }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.pine)
                                .lineLimit(1).minimumScaleFactor(0.72)
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    controls
                }
            }.padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.pine.opacity(0.13))
        } else {
            HStack(spacing: 4) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.subheadline.bold()).lineLimit(1)
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        if !done {
                            Label(state, systemImage: icon).foregroundStyle(color).font(.caption.bold()).lineLimit(2)
                        }
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .multilineTextAlignment(.leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                controls
            }.padding(.leading, 13).padding(.trailing, 4).padding(.vertical, 8)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var controls: some View {
        let size: CGFloat = pinned ? 52 : 44
        let stepper = HStack(spacing: 0) {
            Button(action: minus) {
                Image(systemName: "minus").frame(width: size, height: size).contentShape(Circle())
            }.accessibilityLabel("Eine Packung \(title) weniger")
            Text("\(group.count)").font(pinned ? .title3.bold() : .headline)
                .monospacedDigit().foregroundStyle(.primary).frame(minWidth: pinned ? 30 : 20)
            Button { store.plus(row) } label: {
                Image(systemName: "plus").frame(width: size, height: size)
                    .foregroundStyle(pinned ? Color.white : Color.pine)
                    .background(pinned ? Color.pine : Color.clear, in: Circle()).contentShape(Circle())
            }.accessibilityLabel("Eine weitere Packung \(title)")
        }
        .font(pinned ? .title2.weight(.semibold) : .body.weight(.medium))
        .background(pinned ? Color.surface : Color.pine.opacity(0.09), in: Capsule())
        let trash = Button(role: .destructive, action: remove) {
            Image(systemName: "trash").font(pinned ? .title3 : .body)
                .frame(width: pinned ? 48 : 44, height: pinned ? 48 : 44)
                .background(pinned ? Color.surface : Color.clear, in: Circle()).contentShape(Circle())
        }.accessibilityLabel("Alle Packungen \(title) entfernen")
        return HStack(spacing: pinned ? 10 : 1) {
            if pinned { trash }
            stepper
            if !pinned { trash }
        }.disabled(group.contains(where: \.cancelling))
    }

    private var subtitle: String {
        let source = row.sourceURL != nil ? "Websuche" : row.photoMode == "text" ? "Etikett" : row.job?.provider ?? "Lokal"
        let size = [row.draft?.package_amount ?? row.job?.package_amount, row.draft?.package_unit ?? row.job?.package_unit].compactMap { $0 }.joined(separator: " ")
        let date = row.expiry.map { "MHD " + ShelfDate.show($0) }
        let place = store.journal.stock.place(row.location)
        return (row.incoming ? "↓ " : "↑ ") + [date, place, size.isEmpty ? nil : size, source].compactMap { $0 }.joined(separator: " · ")
    }

    private func status(_ done: Bool, _ review: Bool, _ count: Int) -> String {
        if group.contains(where: { $0.job?.status == "uncertain" }) { return "Buchung prüfen" }
        if group.contains(where: { $0.cancelling }) { return "Wird entfernt" }
        if group.contains(where: { store.dateHint == $0.id }) { return "MHD unklar" }
        if group.contains(where: { store.queued($0.id) || $0.pendingDate != nil }) { return store.online ? "Wird gespeichert" : "Offline · gespeichert" }
        if row.lookup != nil { return !store.online ? "Offline · gespeichert" : row.photoMode == nil ? "KI-Websuche" : "Foto wird gelesen" }
        if group.contains(where: { $0.job?.status == "failed" && $0.job?.booked == false }) { return "Nicht gebucht" }
        if group.contains(where: { $0.job?.status == "failed" }) { return "Änderung prüfen" }
        if review { return "Prüfen · bestätigen" }
        if done { return "\(count)× " + (row.incoming ? "eingelagert" : "entnommen") }
        if group.count > 1 { return "\(count) von \(group.count) gebucht" }
        return row.job?.message?.isEmpty == false ? row.job!.message! : "Produktsuche"
    }
}
