import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import RomanescoKit

/// Semantic colors for Romanesco's clean, high-contrast visual system.
/// Brand colors describe identity and primary action; status colors retain
/// their independent meaning.
enum RomanescoTheme {
    static let canvas = adaptive(light: 0xFAFAF7, dark: 0x11130F)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x1C1F18)
    static let primaryInk = adaptive(light: 0x000000, dark: 0xFFFFFF)
    static let secondaryInk = adaptive(light: 0x60605B, dark: 0xB9BCB4)
    static let divider = adaptive(light: 0xDFE1D8, dark: 0x353A30)
    static let accent = adaptive(light: 0x4F6B32, dark: 0xB8D46A)
    static let highlight = adaptive(light: 0xA9C45A, dark: 0xD1E58B)
    static let wash = adaptive(light: 0xEFF3DD, dark: 0x29311F)

    static let photoCaption = Color.white
    static let photoShade = Color.black

    static let brandTile = adaptive(light: 0xDCE6A1, dark: 0x11130F)
    static let brandMark = adaptive(light: 0x30451F, dark: 0xB8D46A)

    static let success = adaptive(light: 0x207A50, dark: 0x55B98A)
    static let destructive = adaptive(light: 0xB42318, dark: 0xFF746A)
    static let information = adaptive(light: 0x2F67B2, dark: 0x72A7EC)

    static func category(_ aisle: Aisle) -> Color {
        category(aisle.defaultColor)
    }

    static func category(_ color: AisleColor) -> Color {
        switch color {
        case .leaf: adaptive(light: 0x5F7851, dark: 0x91AD80)
        case .clay: adaptive(light: 0xA66A3F, dark: 0xD69A70)
        case .blue: adaptive(light: 0x54748B, dark: 0x8EB0C8)
        case .coral: adaptive(light: 0xA35B54, dark: 0xD88C84)
        case .ice: adaptive(light: 0x587C9F, dark: 0x8CB1D5)
        case .plum: adaptive(light: 0x7C617D, dark: 0xB193B2)
        case .teal: adaptive(light: 0x4F7F83, dark: 0x86B5B8)
        case .ochre: adaptive(light: 0x80653F, dark: 0xB99A6C)
        case .violet: adaptive(light: 0x76658A, dark: 0xAA96C0)
        case .slate: adaptive(light: 0x657078, dark: 0x9AA5AC)
        case .taupe: adaptive(light: 0x877A6D, dark: 0xB8AA9C)
        }
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
#if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
#else
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return NSColor(hex: match == .darkAqua ? dark : light)
        })
#endif
    }
}

#if canImport(UIKit)
private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
#else
private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
#endif

extension View {
    func romanescoScrollableBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(RomanescoTheme.canvas)
    }

    @ViewBuilder
    func romanescoPrimaryListPresentation() -> some View {
#if os(macOS)
        listStyle(.inset(alternatesRowBackgrounds: false))
            .contentMargins(.horizontal, 28, for: .scrollContent)
            .contentMargins(.vertical, 20, for: .scrollContent)
#else
        self
#endif
    }

    /// Dense content lists on iPhone (recipes, shopping): rows run edge to edge with
    /// the system row inset instead of inset-grouped cards, which spent about 20 pt
    /// per side on margins. Settings-like forms keep the grouped style.
    @ViewBuilder
    func romanescoEdgeToEdgeListPresentation() -> some View {
#if os(iOS)
        listStyle(.plain)
            .contentMargins(.horizontal, 0, for: .scrollContent)
#else
        self
#endif
    }

    @ViewBuilder
    func romanescoGroupedFormPresentation() -> some View {
#if os(macOS)
        formStyle(.grouped)
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .contentMargins(.vertical, 24, for: .scrollContent)
#else
        self
#endif
    }

    @ViewBuilder
    func romanescoSettingsPageTitle(_ title: LocalizedStringKey) -> some View {
#if os(macOS)
        safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(RomanescoTheme.primaryInk)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 40)
            .padding(.top, 22)
            .padding(.bottom, 12)
            .background(RomanescoTheme.canvas)
        }
#else
        navigationTitle(title)
#endif
    }

    @ViewBuilder
    func romanescoRecipeHeroPresentation() -> some View {
#if os(macOS)
        frame(maxWidth: .infinity)
            .frame(height: 360)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(RomanescoTheme.divider, lineWidth: 1)
            }
#else
        frame(maxWidth: .infinity)
            .frame(height: 220)
            .clipped()
#endif
    }

    @ViewBuilder
    func romanescoRecipeDetailBodyPadding() -> some View {
#if os(macOS)
        padding(.horizontal, 4)
#else
        padding(.horizontal)
#endif
    }

    @ViewBuilder
    func romanescoRecipeDetailContainer() -> some View {
#if os(macOS)
        frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
#else
        padding(.bottom, 24)
#endif
    }
}

struct RomanescoBrandMark: View {
    enum Backdrop {
        case tile
        case transparent
    }

    var size: CGFloat = 72
    var backdrop: Backdrop = .tile

    var body: some View {
        ZStack {
            if backdrop == .tile {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .fill(RomanescoTheme.brandTile)
            }
            Image("RomanescoBrandMark")
                .resizable()
                .renderingMode(.template)
                .foregroundStyle(RomanescoTheme.brandMark)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct RomanescoEmptyState<Actions: View>: View {
    let title: String
    let systemImage: String
    let message: String
    let actions: Actions

    init(title: String, systemImage: String, message: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(RomanescoTheme.accent)
                .frame(width: 64, height: 64)
                .background(RomanescoTheme.wash, in: Circle())
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(RomanescoTheme.primaryInk)
            Text(message).font(.subheadline).foregroundStyle(RomanescoTheme.secondaryInk)
                .multilineTextAlignment(.center).frame(maxWidth: 340)
            actions
        }
        .padding(24)
    }
}
