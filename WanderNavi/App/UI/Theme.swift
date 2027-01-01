import SwiftUI
import UIKit

// Keep the PWA palette in sRGB. UIKit resolves these colors again on an appearance change.
enum WanderTheme {
    static func rgb(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat(value >> 16) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in rgb(traits.userInterfaceStyle == .dark ? dark : light) })
    }

    private static let nightRGB: UInt32 = 0x101921
    private static let paperRGB: UInt32 = 0xfffdf5
    private static let goldRGB: UInt32 = 0xffc327
    static let night = Color(uiColor: rgb(nightRGB))
    static let paper = Color(uiColor: rgb(paperRGB))
    static let gold = Color(uiColor: rgb(goldRGB))
    static let background = adaptive(light: paperRGB, dark: nightRGB)
    static let bar = adaptive(light: 0xffffff, dark: 0x101c25)
    static let surface = adaptive(light: 0xffffff, dark: 0x192b36)
    static let control = adaptive(light: 0xf1eddf, dark: 0x253947)
    static let panel = adaptive(light: 0xfff7df, dark: 0x14232d)
    static let accent = adaptive(light: 0x734e00, dark: goldRGB)
    static let text = adaptive(light: nightRGB, dark: paperRGB)
    static let secondaryText = adaptive(light: 0x405560, dark: 0xc9d6dd)
    static let mutedText = adaptive(light: 0x52616a, dark: 0xa6b9c3)
    static let border = adaptive(light: 0xc3cdd0, dark: 0x415965)
    static let success = adaptive(light: 0x14633e, dark: 0x72dfa4)
    static let warning = adaptive(light: 0x8b4700, dark: 0xffb56b)
    static let error = adaptive(light: 0xad2431, dark: 0xff8686)

    // Map symbols keep their identity on both Apple Maps and light offline tiles.
    static let routeOutline = Color(uiColor: rgb(0x172734))
    static let track = Color(uiColor: rgb(0xee4163))
    static let waypoint = Color(uiColor: rgb(0x193849))
    static let position = Color(uiColor: rgb(0x1676eb))
    static let mapStart = Color(uiColor: rgb(0x168c64))
    static let mapGoal = Color(uiColor: rgb(0xb42a50))
    static let overview = Color(uiColor: rgb(0x8a59bc))
    static let place = Color(uiColor: rgb(0x5c6670))
    static let collected = Color(uiColor: rgb(0x168458))
    static let check = Color(uiColor: rgb(0x08658c))
    static let osm = Color(uiColor: rgb(0x0b76a7))
}

extension View {
    func wanderScreen() -> some View {
        foregroundStyle(WanderTheme.text)
            .background(WanderTheme.background)
            .toolbarBackground(WanderTheme.bar, for: .navigationBar, .tabBar)
            .toolbarBackground(.visible, for: .navigationBar, .tabBar)
    }

    func wanderList() -> some View {
        scrollContentBackground(.hidden).wanderScreen()
    }

    func wanderRow() -> some View {
        listRowBackground(WanderTheme.surface).listRowSeparatorTint(WanderTheme.border)
    }

    func wanderPanel() -> some View {
        background(WanderTheme.panel)
            .overlay(alignment: .top) { WanderTheme.gold.frame(height: 2).allowsHitTesting(false) }
    }

    func wanderPrimaryButton() -> some View {
        buttonStyle(.borderedProminent).tint(WanderTheme.gold).foregroundStyle(WanderTheme.night)
    }
}
