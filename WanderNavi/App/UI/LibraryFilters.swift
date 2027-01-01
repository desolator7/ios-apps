import SwiftUI

extension View {
    func filterBox(active: Bool) -> some View {
        self.font(.subheadline)
            .foregroundStyle(active ? WanderTheme.accent : WanderTheme.text)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(active ? WanderTheme.panel : WanderTheme.control, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? WanderTheme.accent : WanderTheme.border))
            .contentShape(Rectangle())
    }
}

struct FilterMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var highlight = true

    var body: some View {
        let label = options.first { $0.0 == selection }?.1 ?? title
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options.indices, id: \.self) { i in Text(options[i].1).tag(options[i].0) }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(label).multilineTextAlignment(.leading).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.caption2)
            }.filterBox(active: highlight && options.first?.0 != selection)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(label)
    }
}

// Keep the PWA's 4:5 column ratio, switching to one column for large text sizes.
struct FilterPair<Left: View, Right: View>: View {
    let left: Left
    let right: Right
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 40

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 6) { left; right }
        } else {
            GeometryReader { proxy in
                HStack(spacing: 6) {
                    left.frame(width: max(0, proxy.size.width - 6) * 4 / 9)
                    right
                }
            }.frame(height: max(40, height))
        }
    }
}

private extension TourSortField {
    var title: String {
        switch self {
        case .createdAt: return "Tourdatum"
        case .updatedAt: return "Geändert"
        case .name: return "Name"
        case .location: return "Region"
        case .distance: return "Strecke"
        case .ascent: return "Aufstieg"
        case .descent: return "Abstieg"
        case .duration: return "Dauer"
        case .activity: return "Aktivität"
        case .plannedDate: return "Termin"
        case .lastVisit: return "Zuletzt begangen"
        case .completed: return "Begehungen"
        }
    }

    func direction(descending: Bool) -> String {
        switch self {
        case .name, .location, .activity: return descending ? "Z–A" : "A–Z"
        case .createdAt, .updatedAt, .lastVisit: return descending ? "Neueste" : "Älteste"
        case .plannedDate: return descending ? "Späte" : "Frühe"
        case .distance, .duration: return descending ? "Längste" : "Kürzeste"
        default: return descending ? "Meiste" : "Wenigste"
        }
    }
}

struct TourSorting: View {
    let order: [TourCriterion]
    let guest: Bool
    let change: ([TourCriterion]) -> Void
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var unused: [TourSortField] {
        TourSortField.available(guest: guest).filter { field in !order.contains { $0.field == field } }
    }

    private var summary: String {
        order.map { $0.field.title + ($0.descending ? " ↓" : " ↑") }.joined(separator: " · ")
    }

    private func row(_ index: Int) -> some View {
        let item = order[index]
        let fields = TourSortField.available(guest: guest).filter { $0 == item.field || unused.contains($0) }
        let selection = Binding(get: { item.field }, set: { field in
            var next = order
            next[index] = TourCriterion(field)
            change(next)
        })
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                  : AnyLayout(HStackLayout(spacing: 5))
        return layout {
            if index > 0 {
                Button {
                    var next = order
                    next.swapAt(index, index - 1)
                    change(next)
                } label: {
                    HStack(spacing: 2) { Image(systemName: "chevron.up"); Text(String(index + 1)) }
                        .frame(minWidth: 28, minHeight: 40)
                }.accessibilityLabel(item.field.title + " eine Ebene nach oben")
            } else {
                Text("1").frame(width: 28).foregroundStyle(WanderTheme.secondaryText)
            }
            FilterMenu(title: "Sortierkriterium \(index + 1)", selection: selection,
                       options: fields.map { ($0, $0.title) }, highlight: false)
            Button {
                var next = order
                next[index].descending.toggle()
                change(next)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: item.descending ? "arrow.down" : "arrow.up")
                    Text(item.field.direction(descending: item.descending))
                }
                .frame(minWidth: 68, minHeight: 40)
            }
            .accessibilityLabel(item.field.title + (item.descending ? " absteigend" : " aufsteigend"))
            .accessibilityHint("Sortierrichtung wechseln")
            if order.count > 1 {
                Button {
                    change(order.filter { $0.field != item.field })
                } label: {
                    Image(systemName: "xmark").frame(minWidth: 30, minHeight: 40)
                }.accessibilityLabel(item.field.title + " entfernen")
            }
        }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 6) {
                ForEach(order.indices, id: \.self) { index in row(index) }
                HStack {
                    Button("Kriterium", systemImage: "plus") {
                        if let field = unused.first { change(order + [TourCriterion(field)]) }
                    }.disabled(unused.isEmpty)
                    Spacer()
                    Button("Zurücksetzen", systemImage: "arrow.counterclockwise") {
                        change([TourCriterion(.createdAt)])
                    }.accessibilityLabel("Sortierung zurücksetzen")
                }.frame(minHeight: 40)
            }
        } label: {
            HStack {
                Label("Sortierung", systemImage: "arrow.up.arrow.down").foregroundStyle(WanderTheme.text)
                Spacer(minLength: 4)
                Text(summary).foregroundStyle(WanderTheme.accent).lineLimit(1)
            }.frame(minHeight: 40)
        }
        .padding(.horizontal, 9)
        .font(.subheadline)
        .background(WanderTheme.bar, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(WanderTheme.border))
    }
}
