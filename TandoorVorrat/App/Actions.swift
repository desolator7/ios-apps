import SwiftUI

struct PackSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let group: UUID
    var body: some View {
        NavigationStack {
            List {
                let rows = store.journal.packs.filter { $0.group == group && $0.active }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                    Section("Packung \(rows.count - index) · \(store.journal.stock.place(item.location))") {
                        PackForm(pack: item)
                    }
                }
            }
            .navigationTitle("Packungen").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fertig") { dismiss() } }
        }
    }
}

private struct ShelfDateField: View {
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            TextField("TT.MM.JJJJ", text: Binding(
                get: { text },
                set: { if let formatted = ShelfDate.formatInput($0) { text = formatted } }
            ))
            .keyboardType(.numberPad)
            .monospacedDigit()
            .accessibilityLabel("Mindesthaltbarkeitsdatum")
            .accessibilityHint("Tag, Monat und Jahr oder Monat und vierstelliges Jahr als Ziffern eingeben.")
            if let iso = ShelfDate.manual(text), text != ShelfDate.show(iso) {
                Text(ShelfDate.show(iso)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct PackForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let pack: Pack
    @State private var date = ""
    @State private var deleting = false

    var body: some View {
        if let code = pack.barcode { Text(code).font(.footnote.monospacedDigit()).foregroundStyle(.secondary) }
        if let reason = pack.error ?? pack.job?.message, !reason.isEmpty { Text(reason).foregroundStyle(.orange) }
        if let addr = pack.sourceURL ?? pack.job?.source_url, let url = URL(string: addr), url.scheme == "https" {
            Link("Produktquelle · " + (url.host ?? "Web"), destination: url)
        }
        if pack.job?.status == "uncertain" {
            Label("Buchung zuerst in Tandoor prüfen", systemImage: "exclamationmark.triangle")
        } else if store.queued(pack.id) || pack.cancelling {
            Label(store.online ? "Übertragung läuft" : "Offline gespeichert", systemImage: "clock")
        } else if pack.lookup != nil {
            ProgressView("KI-Auswertung")
        } else {
            if pack.job?.booked == true {
                Label(pack.title, systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
            } else if pack.job?.status == "failed", pack.barcode != nil, let name = pack.job?.name {
                Label(name, systemImage: "barcode")
                Button("Buchung erneut versuchen", systemImage: "arrow.clockwise") {
                    store.command(Command(item: pack.id, kind: "retry"))
                    dismiss()
                }
            } else if pack.reviewing {
                ProductForm(pack: pack, details: pack.draft ?? Details(name: pack.job?.name ?? "", brand: pack.job?.brand,
                            package_amount: pack.job?.package_amount, package_unit: pack.job?.package_unit))
                if pack.barcode != nil {
                    Button("Etikett derselben Packung fotografieren", systemImage: "camera") {
                        store.pendingPhoto = pack.id
                        dismiss()
                    }
                    Button("EAN erneut prüfen", systemImage: "arrow.clockwise") {
                        store.command(Command(item: pack.id, kind: "retry"))
                        dismiss()
                    }
                }
            } else { ProgressView("Verarbeitung") }
            if pack.incoming {
                if store.dateHint == pack.id { Text("MHD unklar. Erneut auf das Datum tippen oder eintragen.").foregroundStyle(.orange) }
                HStack {
                    ShelfDateField(text: $date)
                    Button("MHD setzen") {
                        if let iso = ShelfDate.manual(date) { store.date(pack.id, iso) }
                    }
                    .buttonStyle(.borderless).disabled(ShelfDate.manual(date) == nil)
                }
                .onAppear { date = pack.expiry.map { ShelfDate.show($0) } ?? "" }
                if pack.expiry != nil {
                    Button("MHD leeren") { date = ""; store.date(pack.id, nil) }
                }
            }
            Button("Diese Packung zurücknehmen", role: .destructive) { deleting = true }
                .confirmationDialog("Diese Packung zurücknehmen?", isPresented: $deleting, titleVisibility: .visible) {
                    Button("Zurücknehmen", role: .destructive) { store.cancel(pack); dismiss() }
                }
        }
    }
}

struct ProductForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let pack: Pack
    @State var details: Details
    @State private var amount = ""
    @State private var unit = "g"
    var body: some View {
        Group {
            TextField("Bezeichnung", text: $details.name)
            TextField("Marke (optional)", text: Binding(get: { details.brand ?? "" }, set: { details.brand = $0 }))
            HStack {
                TextField("Nettoinhalt (optional)", text: $amount).keyboardType(.decimalPad)
                Picker("Einheit", selection: $unit) {
                    ForEach(["g","kg","ml","l"], id: \.self) { Text($0) }
                }.labelsHidden()
            }
            Button(pack.incoming ? "Bestätigen und einlagern" : "Bestätigen und entnehmen") {
                details.package_amount = Decimal.input(amount).map { NSDecimalNumber(decimal: $0).stringValue }
                details.package_unit = amount.isEmpty ? nil : unit
                store.command(Command(item: pack.id, kind: "confirm", location: pack.location,
                                      direction: pack.direction, details: details, expires: pack.expiry))
                dismiss()
            }.buttonStyle(.borderedProminent)
                .disabled(details.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          (!amount.isEmpty && (Decimal.input(amount) ?? 0) <= 0))
        }.onAppear {
            amount = details.package_amount ?? ""
            unit = details.package_unit ?? "g"
        }
    }
}

struct StockScreen: View {
    @EnvironmentObject var store: Store
    @Binding var settings: Bool
    @State private var query = ""
    @State private var active: Article?
    @State private var deletion: StockSelection?
    private var stock: Stock { store.journal.stock }

    var body: some View {
        let groups = stock.articles
        let rows = stock.filter(groups, location: store.location, query: query)
        NavigationStack {
            List {
                header(groups)
                    .buttonStyle(.borderless)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 10, trailing: 16))
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
                if rows.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "Keine Bestände" : "Keine Treffer", systemImage: "shippingbox")
                        .listRowSeparator(.hidden).listRowBackground(Color.clear)
                }
                ForEach(rows) { group in
                    articleRow(group)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        .listRowSeparator(.hidden).listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button { deletion = .article(group) } label: {
                                Label("Alle löschen", systemImage: "trash")
                            }.tint(.red).disabled(!store.online || store.journal.stockBusy)
                        }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Color.canvas)
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if store.journal.removal != nil { StockFeedback() }
            }
            .refreshable { store.refresh() }
            .navigationTitle("Vorräte").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Aktualisieren", systemImage: "arrow.clockwise") { store.refresh() } }
                ToolbarItem(placement: .topBarTrailing) { Gear(settings: $settings) }
            }
            .modifier(ConfirmStockRemoval(selection: $deletion))
        }
        .onAppear { store.refresh() }
        .sheet(item: $active) { group in StockLots(group: group) }
    }

    private func header(_ groups: [Article]) -> some View {
        VStack(spacing: 14) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Name, Marke oder EAN an allen Orten", text: $query).autocorrectionDisabled()
                if !query.isEmpty { Button("Löschen", systemImage: "xmark.circle.fill") { query = "" }.labelStyle(.iconOnly) }
            }.padding(12).background(Color.surface, in: RoundedRectangle(cornerRadius: 16))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(stock.locations) { place in
                    let chosen = store.location == place.id && query.isEmpty
                    Button { store.location = place.id; query = "" } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Image(systemName: place.name.localizedCaseInsensitiveContains("gefrier") ? "snowflake" : "cabinet.fill")
                                Spacer()
                                if chosen { Image(systemName: "checkmark.circle.fill") }
                            }
                            Text(place.name).font(.headline).lineLimit(1).minimumScaleFactor(0.65)
                            Text("\(groups.filter { $0.first.location == place.id }.count) Artikel").font(.caption.bold()).opacity(0.82)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                            .foregroundStyle(chosen ? Color.white : Color.primary)
                            .background(chosen ? Color.pine : Color.surface, in: RoundedRectangle(cornerRadius: 18))
                    }
                }
            }
            if let date = store.journal.refreshed {
                HStack(spacing: 5) {
                    Image(systemName: store.online ? "checkmark.circle" : "wifi.slash")
                    Text(store.online ? "Stand" : "Offline · Stand")
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                    Spacer()
                }.font(.caption).foregroundStyle(.secondary)
            }
            if let result = store.journal.result, result.status != "queued" {
                Label(result.booked ? "Bestand aktualisiert" : (result.message ?? "Wird gespeichert"),
                      systemImage: result.booked ? "checkmark.circle.fill" : "info.circle")
                    .foregroundStyle(result.booked ? Color.pine : Color.orange).font(.subheadline)
            }
            HStack {
                Text(query.isEmpty ? stock.place(store.location) : "Alle Orte").font(.headline)
                Spacer()
                if query.isEmpty && store.location > 0 {
                    Button("Hier scannen", systemImage: "barcode.viewfinder") { store.tab = 0 }.font(.footnote.bold())
                }
            }
        }
    }

    private func articleRow(_ group: Article) -> some View {
        Button { active = group } label: {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.first.name).font(.headline)
                    if let brand = group.first.brand, !brand.isEmpty { Text(brand).font(.caption) }
                    if !query.isEmpty { Text(stock.place(group.first.location)).font(.caption.bold()).foregroundStyle(Color.pine) }
                    Text(group.first.expires.map { "MHD " + ShelfDate.show($0) } ?? "Kein MHD")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text(group.quantity).font(.headline.monospacedDigit())
                    if group.lots.count > 1 { Text("\(group.lots.count) Packungen").font(.caption) }
                }
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }.padding(14).background(Color.surface, in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain)
    }
}

private struct ConfirmStockRemoval: ViewModifier {
    @EnvironmentObject var store: Store
    @Binding var selection: StockSelection?

    func body(content: Content) -> some View {
        content.confirmationDialog(selection?.title ?? "Löschen?", isPresented: Binding(
            get: { selection != nil }, set: { if !$0 { selection = nil } }),
            titleVisibility: .visible, presenting: selection) { target in
                Button(target.lots.count > 1 ? "Alle löschen" : "Löschen", role: .destructive) {
                    store.removeStock(target)
                }.disabled(!store.online || store.journal.stockBusy)
                Button("Abbrechen", role: .cancel) {}
            } message: { target in
                Text(target.description(in: store.journal.stock))
            }
    }
}

private struct StockFeedback: View {
    @EnvironmentObject var store: Store

    var body: some View {
        if let batch = store.journal.removal {
            HStack(spacing: 10) {
                if batch.running {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: batch.issue == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(batch.issue == nil ? Color.pine : Color.orange)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(batch.name).font(.subheadline.bold())
                    Text("\(batch.completed) von \(batch.total) gelöscht").font(.subheadline.monospacedDigit())
                    if let issue = batch.issue { Text(issue).font(.footnote).foregroundStyle(.orange) }
                    if batch.running && !store.online { Text("Wartet auf Verbindung").font(.footnote) }
                }
                Spacer()
                if !batch.running {
                    Button("Ausblenden", systemImage: "xmark.circle.fill") { store.clearRemoval() }
                        .labelStyle(.iconOnly).foregroundStyle(.secondary).frame(width: 44, height: 44)
                }
            }.padding(.horizontal, 16).padding(.vertical, 8)
                .background(.regularMaterial).accessibilityElement(children: .contain)
        }
    }
}

private struct LotDestination: Hashable {
    let lot: Lot
    let action: String
}

private struct StockLots: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let group: Article
    @State private var deletion: StockSelection?
    @State private var path: [LotDestination] = []

    var body: some View {
        let stock = store.journal.stock
        let current = stock.articles.first(where: { $0.id == group.id })?.lots ?? []
        NavigationStack(path: $path) {
            List {
                if current.isEmpty {
                    ContentUnavailableView("Keine Packungen mehr", systemImage: "shippingbox")
                }
                ForEach(current) { lot in
                    NavigationLink(value: LotDestination(lot: lot, action: "remove")) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(lot.quantity) · \(ShelfDate.show(lot.expires))").font(.headline)
                            Text([stock.place(lot.location), lot.shelf, "Nr. \(lot.id)"].compactMap { $0 }.joined(separator: " · ")).font(.caption)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button { deletion = .lot(lot) } label: {
                            Label("Löschen", systemImage: "trash")
                        }.tint(.red).disabled(!store.online || store.journal.stockBusy)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button { path.append(LotDestination(lot: lot, action: "expires")) } label: {
                            Label("MHD ändern", systemImage: "calendar")
                        }.tint(Color.pine)
                        if stock.locations.contains(where: { $0.id != lot.location }) {
                            Button { path.append(LotDestination(lot: lot, action: "move")) } label: {
                                Label("Umlagern", systemImage: "arrow.left.arrow.right")
                            }.tint(.blue)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if store.journal.removal?.articleID == group.id { StockFeedback() }
            }
            .refreshable { store.refresh() }
            .navigationTitle(group.first.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fertig") { dismiss() } }
            .navigationDestination(for: LotDestination.self) { target in
                EditLot(lot: target.lot, initialAction: target.action)
            }
            .modifier(ConfirmStockRemoval(selection: $deletion))
        }
    }
}

struct EditLot: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let lot: Lot
    @State private var action: String
    @State private var quantity: String
    @State private var date: String
    @State private var target = 0
    @State private var submitted: UUID?
    init(lot: Lot, initialAction: String) {
        self.lot = lot
        _action = State(initialValue: initialAction)
        _quantity = State(initialValue: lot.value.german)
        _date = State(initialValue: lot.expires.map { ShelfDate.show($0) } ?? "")
    }

    private var valid: Bool {
        if action == "expires" {
            if date.isEmpty { return lot.expires != nil }
            guard let iso = ShelfDate.manual(date) else { return false }
            return iso != lot.expires
        }
        guard let value = Decimal.input(quantity) else { return false }
        return action == "set" || (value > 0 && value <= lot.value && (action != "move" || target != 0))
    }
    var body: some View {
        Form {
            Section(lot.name) {
                LabeledContent("Bestand", value: lot.quantity)
                LabeledContent("Ort", value: store.journal.stock.place(lot.location))
                LabeledContent("MHD", value: ShelfDate.show(lot.expires))
            }
            Section {
                Picker("Aktion", selection: $action) {
                    Text("Entnehmen").tag("remove")
                    Text("Korrigieren").tag("set")
                    Text("Umlagern").tag("move")
                    Text("MHD ändern").tag("expires")
                }
                if action == "expires" {
                    ShelfDateField(text: $date)
                    Button("MHD leeren") { date = "" }
                } else {
                    HStack {
                        Text(action == "set" ? "Neuer Bestand" : "Menge")
                        TextField("Menge", text: $quantity).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        Text(lot.unit ?? "Stück")
                    }
                    if action == "move" {
                        Picker("Ziel", selection: $target) {
                            Text("Bitte auswählen").tag(0)
                            ForEach(store.journal.stock.locations.filter { $0.id != lot.location }) { Text($0.name).tag($0.id) }
                        }
                    }
                }
            }
            if let submitted {
                if let result = store.journal.result, result.id == submitted && result.isOpen {
                    Text(result.message ?? "Buchung prüfen").foregroundStyle(.orange)
                } else { ProgressView("Wird gespeichert") }
            } else {
                Button(action == "expires" && date.isEmpty ? "MHD entfernen" : "Änderung buchen") {
                    let id = UUID()
                    let amount = Decimal.input(quantity).map { NSDecimalNumber(decimal: $0).stringValue }
                    let command = Command(item: id, kind: "manage", location: lot.location,
                        expires: action == "expires" ? ShelfDate.manual(date) : nil,
                        entry: lot.id, expected: lot.expected, action: action, target: action == "move" ? target : nil,
                        amount: action == "expires" ? nil : amount)
                    if store.editStock(command) { submitted = id }
                }.disabled(!valid || !store.online || store.journal.stockBusy)
            }
            if !store.online { Text("Änderungen sind nach dem Wiederverbinden möglich.") }
        }.navigationTitle("Packung bearbeiten").navigationBarTitleDisplayMode(.inline)
            .onChange(of: store.journal.adjustment) { _, value in
                if value == nil { submitted = nil }
            }
            .onChange(of: store.journal.result?.seq) { _, _ in
                if let submitted, store.journal.result?.id == submitted, store.journal.result?.booked == true { dismiss() }
            }
    }
}
