import SwiftUI

@main
struct HalloWeltApp: App {
    var body: some Scene {
        WindowGroup { GreetingView() }
    }
}

struct GreetingView: View {
    @State private var greeted = false
    private let ink = Color(red: 0.12, green: 0.16, blue: 0.32)

    var body: some View {
        ZStack {
            Color(red: 1, green: 0.97, blue: 0.90).ignoresSafeArea()
            VStack(spacing: 24) {
                Text(greeted ? "👋" : "🌍")
                    .font(.system(size: 104))
                    .accessibilityHidden(true)
                Text(greeted ? "Hallo zurück!" : "Hallo, Welt!")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(ink)
                Button {
                    greeted.toggle()
                } label: {
                    Text(greeted ? "Nochmal" : "Zurückwinken")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 184, height: 54)
                        .background(ink)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
