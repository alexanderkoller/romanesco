import SwiftUI
import UIKit
import SaffronKit

/// Semantic colors for the Saffron & Ink visual system. Brand colors describe
/// identity and primary action; status colors retain their independent meaning.
enum SaffronTheme {
    static let canvas = adaptive(light: 0xFAF8F4, dark: 0x15120F)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x211C17)
    static let primaryInk = adaptive(light: 0x241C14, dark: 0xF7F1E8)
    static let secondaryInk = adaptive(light: 0x6B6259, dark: 0xBEB4A8)
    static let divider = adaptive(light: 0xE8E1D7, dark: 0x3A3128)
    static let accent = adaptive(light: 0x9A5700, dark: 0xFFBE4A)
    static let highlight = adaptive(light: 0xF2B134, dark: 0xD99522)
    static let wash = adaptive(light: 0xFFF2D6, dark: 0x352714)

    static let success = adaptive(light: 0x207A50, dark: 0x55B98A)
    static let destructive = adaptive(light: 0xB42318, dark: 0xFF746A)
    static let information = adaptive(light: 0x2F67B2, dark: 0x72A7EC)

    static func category(_ aisle: Aisle) -> Color {
        switch aisle {
        case .produce: adaptive(light: 0x5F7851, dark: 0x91AD80)
        case .bakery: adaptive(light: 0xA66A3F, dark: 0xD69A70)
        case .dairy: adaptive(light: 0x54748B, dark: 0x8EB0C8)
        case .meatFish: adaptive(light: 0xA35B54, dark: 0xD88C84)
        case .frozen: adaptive(light: 0x587C9F, dark: 0x8CB1D5)
        case .pantry: adaptive(light: 0x7C617D, dark: 0xB193B2)
        case .chilled: adaptive(light: 0x4F7F83, dark: 0x86B5B8)
        case .beverages: adaptive(light: 0x80653F, dark: 0xB99A6C)
        case .drugstore: adaptive(light: 0x76658A, dark: 0xAA96C0)
        case .household: adaptive(light: 0x657078, dark: 0x9AA5AC)
        case .other: adaptive(light: 0x877A6D, dark: 0xB8AA9C)
        }
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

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

extension View {
    func saffronScrollableBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(SaffronTheme.canvas)
    }
}

struct SaffronBrandMark: View {
    var size: CGFloat = 72

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(SaffronTheme.highlight)
            SaffronSoftStroke()
                .stroke(
                    SaffronTheme.primaryInk,
                    style: StrokeStyle(lineWidth: size * 0.133, lineCap: .round, lineJoin: .round)
                )
                .padding(size * 0.09)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

}

private struct SaffronSoftStroke: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.69, y: rect.minY + rect.height * 0.26))
        path.addCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.37, y: rect.minY + rect.height * 0.40),
            control1: CGPoint(x: rect.minX + rect.width * 0.62, y: rect.minY + rect.height * 0.14),
            control2: CGPoint(x: rect.minX + rect.width * 0.22, y: rect.minY + rect.height * 0.23)
        )
        path.addCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.58, y: rect.minY + rect.height * 0.55),
            control1: CGPoint(x: rect.minX + rect.width * 0.41, y: rect.minY + rect.height * 0.51),
            control2: CGPoint(x: rect.minX + rect.width * 0.66, y: rect.minY + rect.height * 0.50)
        )
        path.addCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.31, y: rect.minY + rect.height * 0.74),
            control1: CGPoint(x: rect.minX + rect.width * 0.78, y: rect.minY + rect.height * 0.67),
            control2: CGPoint(x: rect.minX + rect.width * 0.58, y: rect.minY + rect.height * 0.91)
        )
        return path
    }
}

struct SaffronEmptyState<Actions: View>: View {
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
                .foregroundStyle(SaffronTheme.accent)
                .frame(width: 64, height: 64)
                .background(SaffronTheme.wash, in: Circle())
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(SaffronTheme.primaryInk)
            Text(message).font(.subheadline).foregroundStyle(SaffronTheme.secondaryInk)
                .multilineTextAlignment(.center).frame(maxWidth: 340)
            actions
        }
        .padding(24)
    }
}
