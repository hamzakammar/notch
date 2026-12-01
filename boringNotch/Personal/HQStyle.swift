//
//  HQStyle.swift
//  boringNotch
//
//  Dark palette from hq/web/css/tokens.css, type sizes and capsule buttons
//  from the HQ Mac note. Used only by the HQ tab.
//

import SwiftUI

enum HQColor {
    static let bg = srgb(0x12, 0x12, 0x14)
    static let elevated = srgb(0x1E, 0x1E, 0x21)
    static let grouped = srgb(0x1A, 0x1A, 0x1D)
    static let fill = Color(.sRGB, red: 130 / 255, green: 130 / 255, blue: 140 / 255, opacity: 0.12)
    static let fill2 = Color(.sRGB, red: 130 / 255, green: 130 / 255, blue: 140 / 255, opacity: 0.18)
    static let fill3 = Color(.sRGB, red: 130 / 255, green: 130 / 255, blue: 140 / 255, opacity: 0.26)
    static let hairline = Color(.sRGB, red: 235 / 255, green: 235 / 255, blue: 245 / 255, opacity: 0.09)
    static let hairlineStrong = Color(.sRGB, red: 235 / 255, green: 235 / 255, blue: 245 / 255, opacity: 0.16)
    static let text = srgb(0xEC, 0xEC, 0xEF)
    static let text2 = srgb(0xA4, 0xA6, 0xAD)
    static let text3 = srgb(0x75, 0x77, 0x7F)
    static let accent = srgb(0x7B, 0x9C, 0xFF)
    static let accentHover = srgb(0x8E, 0xAB, 0xFF)
    static let accentInk = srgb(0x0B, 0x14, 0x33)
    static let accentWeak = Color(.sRGB, red: 123 / 255, green: 156 / 255, blue: 255 / 255, opacity: 0.13)
    static let ok = srgb(0x4C, 0xC4, 0x88)
    static let warn = srgb(0xEA, 0xA2, 0x4A)
    static let danger = srgb(0xFF, 0x7A, 0x6B)
    static let dangerWeak = Color(.sRGB, red: 255 / 255, green: 122 / 255, blue: 107 / 255, opacity: 0.12)
    static let review = srgb(0xB5, 0x97, 0xF2)

    static func status(_ status: String) -> Color {
        switch status {
        case "ready": return accent
        case "in_progress": return warn
        case "blocked": return danger
        case "review": return review
        case "done": return ok
        default: return text3
        }
    }

    private static func srgb(_ red: Int, _ green: Int, _ blue: Int) -> Color {
        Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, opacity: 1)
    }
}

enum HQType {
    static let title = Font.system(size: 15, weight: .semibold)
    static let body = Font.system(size: 13, weight: .regular)
    static let button = Font.system(size: 13, weight: .medium)
    static let label = Font.system(size: 11, weight: .semibold)
    static let status = Font.system(size: 11, weight: .medium)
}

/// Capsule buttons drawn by the tab. A non-activating panel makes native
/// bordered buttons look disabled even when they work.
struct HQButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, plain, danger }
    var kind: Kind = .secondary
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        HQButtonBody(configuration: configuration, kind: kind, compact: compact)
    }
}

private struct HQButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: HQButtonStyle.Kind
    let compact: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    var body: some View {
        configuration.label
            .font(compact ? HQType.label : kind == .primary ? Font.system(size: 13, weight: .semibold) : HQType.button)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 9 : kind == .plain ? 8 : 13)
            .frame(height: compact ? 22 : 28)
            .background { Capsule(style: .continuous).fill(fill) }
            .contentShape(Capsule(style: .continuous))
            .opacity(enabled ? 1 : 0.45)
            .onHover { hover = $0 && enabled }
            .animation(.easeOut(duration: 0.12), value: hover)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return HQColor.accentInk
        case .secondary: return HQColor.text
        case .plain: return hover ? HQColor.text : HQColor.text2
        case .danger: return HQColor.danger
        }
    }

    private var fill: Color {
        let pressed = configuration.isPressed
        switch kind {
        case .primary:
            return (hover ? HQColor.accentHover : HQColor.accent).opacity(pressed ? 0.78 : 1)
        case .secondary:
            return pressed ? HQColor.fill3 : (hover ? HQColor.fill2 : HQColor.fill)
        case .plain:
            return pressed ? HQColor.fill2 : (hover ? HQColor.fill : .clear)
        case .danger:
            return pressed ? HQColor.dangerWeak.opacity(1.4) : HQColor.dangerWeak
        }
    }
}

struct HQField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(HQType.body)
            .foregroundStyle(HQColor.text)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(HQColor.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(HQColor.hairlineStrong, lineWidth: 1)
            }
    }
}
