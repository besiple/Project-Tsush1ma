//
//  DopamineTheme.swift
//  Tsush1ma
//
//  Exact theme definitions extracted from Dopamine 3.0.13 Themes.plist.
//

import SwiftUI
import UIKit

struct DOTheme: Identifiable, Equatable {
    let key: String
    let name: String
    let actionMenuColorHex: UInt32   // ARGB
    let windowColorHex: UInt32       // ARGB
    let blur: CGFloat
    let titleShadow: Bool
    let usesAssetBackground: Bool
    let gradientColors: [Color]
    let accentColor: Color

    var id: String { key }

    var actionMenuColor: Color { Color(argb: actionMenuColorHex) }
    var windowColor: Color { Color(argb: windowColorHex) }

    static let separator = Color.white.opacity(0.18)
    static let text = Color.white
    static let textDim = Color.white.opacity(0.62)
    static let textMuted = Color.white.opacity(0.45)
    static let ready = Color(red: 0.45, green: 0.88, blue: 0.55)
    static let working = Color(red: 1.00, green: 0.82, blue: 0.28)
    static let failed = Color(red: 1.00, green: 0.32, blue: 0.28)

    static let allThemes: [DOTheme] = [
        DOTheme(
            key: "red",
            name: "Blood Sky",
            actionMenuColorHex: 0x5F560808,
            windowColorHex: 0x600A0404,
            blur: 25,
            titleShadow: false,
            usesAssetBackground: true,
            gradientColors: [
                Color(red: 0.56, green: 0.05, blue: 0.05),
                Color(red: 0.22, green: 0.02, blue: 0.02),
                Color(red: 0.04, green: 0.01, blue: 0.01)
            ],
            accentColor: Color(red: 0.96, green: 0.28, blue: 0.22)
        ),
        DOTheme(
            key: "default",
            name: "Dopamine",
            actionMenuColorHex: 0x723F3F3F,
            windowColorHex: 0x994C4C4C,
            blur: 18,
            titleShadow: false,
            usesAssetBackground: false,
            gradientColors: [
                Color(red: 0.14, green: 0.54, blue: 0.36),
                Color(red: 0.06, green: 0.24, blue: 0.18),
                Color(red: 0.03, green: 0.05, blue: 0.05)
            ],
            accentColor: Color(red: 0.38, green: 0.86, blue: 0.58)
        ),
        DOTheme(
            key: "blue",
            name: "Deep Blue Sky",
            actionMenuColorHex: 0x3F0C2571,
            windowColorHex: 0x6004050A,
            blur: 40,
            titleShadow: false,
            usesAssetBackground: false,
            gradientColors: [
                Color(red: 0.09, green: 0.27, blue: 0.68),
                Color(red: 0.04, green: 0.10, blue: 0.32),
                Color(red: 0.02, green: 0.02, blue: 0.06)
            ],
            accentColor: Color(red: 0.35, green: 0.62, blue: 1.00)
        ),
        DOTheme(
            key: "purple",
            name: "Desert Dusk",
            actionMenuColorHex: 0x4F150C71,
            windowColorHex: 0x6008040A,
            blur: 35,
            titleShadow: false,
            usesAssetBackground: false,
            gradientColors: [
                Color(red: 0.34, green: 0.15, blue: 0.58),
                Color(red: 0.16, green: 0.06, blue: 0.28),
                Color(red: 0.04, green: 0.02, blue: 0.06)
            ],
            accentColor: Color(red: 0.68, green: 0.44, blue: 1.00)
        ),
        DOTheme(
            key: "ellekit",
            name: "ElleKit",
            actionMenuColorHex: 0x3F610C71,
            windowColorHex: 0x6009040A,
            blur: 18,
            titleShadow: true,
            usesAssetBackground: false,
            gradientColors: [
                Color(red: 0.58, green: 0.12, blue: 0.52),
                Color(red: 0.24, green: 0.04, blue: 0.26),
                Color(red: 0.05, green: 0.02, blue: 0.06)
            ],
            accentColor: Color(red: 0.90, green: 0.42, blue: 0.88)
        )
    ]

    static func theme(for key: String) -> DOTheme {
        allThemes.first(where: { $0.key == key }) ?? allThemes[0]
    }
}

extension Color {
    init(argb: UInt32) {
        let a = Double((argb >> 24) & 0xFF) / 255.0
        let r = Double((argb >> 16) & 0xFF) / 255.0
        let g = Double((argb >> 8) & 0xFF) / 255.0
        let b = Double(argb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

final class DOThemeStore: ObservableObject {
    static let shared = DOThemeStore()
    @AppStorage("do.selectedThemeKey") var selectedKey: String = "red" {
        willSet { objectWillChange.send() }
    }

    var current: DOTheme {
        DOTheme.theme(for: selectedKey)
    }
}

// MARK: - Dopamine Glass / Background Primitives

struct DOBackgroundView: View {
    @ObservedObject var themeStore = DOThemeStore.shared

    var body: some View {
        let theme = themeStore.current
        GeometryReader { proxy in
            ZStack {
                Color.black

                if theme.usesAssetBackground {
                    Image("Background")
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else {
                    LinearGradient(
                        colors: theme.gradientColors,
                        startPoint: .topTrailing,
                        endPoint: .bottomLeading
                    )
                    .overlay(
                        RadialGradient(
                            colors: [theme.accentColor.opacity(0.45), .clear],
                            center: UnitPoint(x: 0.82, y: 0.22),
                            startRadius: 20,
                            endRadius: max(proxy.size.width, proxy.size.height) * 0.72
                        )
                    )
                    .blur(radius: theme.blur * 0.65)
                    .scaleEffect(1.12)
                }

                theme.windowColor
                LinearGradient(
                    colors: [Color.black.opacity(0.08), .clear, Color.black.opacity(0.55)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: theme.key)
    }
}

struct DOMenuCardModifier: ViewModifier {
    @ObservedObject var themeStore = DOThemeStore.shared
    var cornerRadius: CGFloat = 14

    func body(content: Content) -> some View {
        let theme = themeStore.current
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(theme.actionMenuColor)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1.0 / UIScreen.main.scale)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func doMenuCard(cornerRadius: CGFloat = 14) -> some View {
        modifier(DOMenuCardModifier(cornerRadius: cornerRadius))
    }
}

enum DOGlobalAppearance {
    static var isSmallDevice: Bool {
        UIScreen.main.bounds.height <= 667
    }

    static var horizontalMargin: CGFloat {
        isSmallDevice ? 20 : 30
    }

    static var menuRowHeight: CGFloat {
        isSmallDevice ? 50 : 56
    }

    static var jailbreakButtonHeight: CGFloat {
        isSmallDevice ? 56 : 62
    }

    static func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
    }
}
