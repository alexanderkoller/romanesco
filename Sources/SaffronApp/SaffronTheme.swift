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
    enum Backdrop {
        case tile
        case transparent
    }

    @Environment(\.colorScheme) private var colorScheme
    var size: CGFloat = 72
    var backdrop: Backdrop = .tile

    var body: some View {
        let tileColor = colorScheme == .dark ? SaffronTheme.canvas : SaffronTheme.highlight
        let foreground = colorScheme == .dark ? SaffronTheme.accent : SaffronTheme.primaryInk

        ZStack {
            if backdrop == .tile {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .fill(tileColor)
                SaffronPotShape().fill(foreground)
                SaffronPotLetter().fill(tileColor)
            } else {
                ZStack {
                    SaffronPotShape().fill(foreground)
                    SaffronPotLetter()
                        .fill(.black)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

}

private struct SaffronIconGrid {
    let scale: CGFloat
    let offsetX: CGFloat
    let offsetY: CGFloat

    init(in rect: CGRect) {
        scale = min(rect.width, rect.height) / 1024
        offsetX = rect.midX - 512 * scale
        offsetY = rect.midY - 512 * scale
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: offsetX + x * scale, y: offsetY + y * scale)
    }
}

private struct SaffronPotShape: Shape {
    func path(in rect: CGRect) -> Path {
        let grid = SaffronIconGrid(in: rect)
        var path = Path()

        var body = Path()
        body.move(to: grid.point(214, 372))
        body.addLine(to: grid.point(810, 372))
        body.addLine(to: grid.point(810, 728))
        body.addQuadCurve(to: grid.point(680, 858), control: grid.point(810, 858))
        body.addLine(to: grid.point(344, 858))
        body.addQuadCurve(to: grid.point(214, 728), control: grid.point(214, 858))
        body.closeSubpath()
        path.addPath(body)

        var lid = Path()
        lid.move(to: grid.point(216, 342))
        lid.addCurve(
            to: grid.point(808, 342),
            control1: grid.point(256, 256),
            control2: grid.point(768, 256)
        )
        lid.closeSubpath()
        path.addPath(lid)
        path.addPath(
            lid.strokedPath(
                StrokeStyle(lineWidth: 20 * grid.scale, lineCap: .round, lineJoin: .round)
            )
        )

        var knob = Path()
        knob.move(to: grid.point(512, 274))
        knob.addLine(to: grid.point(512, 240))
        path.addPath(
            knob.strokedPath(StrokeStyle(lineWidth: 72 * grid.scale, lineCap: .round))
        )

        var handles = Path()
        handles.move(to: grid.point(172, 452))
        handles.addLine(to: grid.point(214, 452))
        handles.move(to: grid.point(810, 452))
        handles.addLine(to: grid.point(852, 452))
        path.addPath(
            handles.strokedPath(StrokeStyle(lineWidth: 56 * grid.scale, lineCap: .round))
        )

        return path
    }
}

private struct SaffronPotLetter: Shape {
    func path(in rect: CGRect) -> Path {
        let grid = SaffronIconGrid(in: rect)
        var path = Path()
        path.move(to: grid.point(606.6, 509.4))
        path.addCurve(
            to: grid.point(514.2, 469.8),
            control1: grid.point(586.8, 484.1),
            control2: grid.point(553.8, 469.8)
        )
        path.addCurve(
            to: grid.point(427.3, 539.1),
            control1: grid.point(463.6, 469.8),
            control2: grid.point(427.3, 498.4)
        )
        path.addCurve(
            to: grid.point(514.2, 611.7),
            control1: grid.point(427.3, 579.8),
            control2: grid.point(461.4, 597.4)
        )
        path.addCurve(
            to: grid.point(607.7, 689.8),
            control1: grid.point(571.4, 627.1),
            control2: grid.point(607.7, 646.9)
        )
        path.addCurve(
            to: grid.point(513.1, 760.2),
            control1: grid.point(607.7, 734.9),
            control2: grid.point(567, 760.2)
        )
        path.addCurve(
            to: grid.point(416.3, 716.2),
            control1: grid.point(470.2, 760.2),
            control2: grid.point(433.9, 743.7)
        )
        return path.strokedPath(
            StrokeStyle(lineWidth: 84 * grid.scale, lineCap: .round, lineJoin: .round)
        )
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
