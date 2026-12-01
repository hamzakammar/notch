//
//  HQStyle.swift
//  boringNotch
//
//  The HQ Mac note's colours, type, and controls (hq/mac-app Theme.swift).
//  The notch forces dark mode, so this is the note's warm graphite paper.
//

import SwiftUI

/// Warm paper in light mode, warm graphite in dark mode. Text is ink.
struct HQPalette {
    let paper: Color
    let edge: Color
    let ink: Color
    let ink2: Color
    let ink3: Color
    let rule: Color
    let field: Color
    let fieldBorder: Color
    let fieldFocus: Color
    let accent: Color
    let primaryFill: Color
    let primaryText: Color
    let secondaryFill: Color
    let secondaryHover: Color
    let danger: Color
    let isDark: Bool

    static func make(dark: Bool, highContrast: Bool) -> HQPalette {
        func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color {
            Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
        }
        let hc = highContrast
        if dark {
            let ink = (r: 242.0, g: 236.0, b: 222.0)
            return HQPalette(
                paper: rgb(44, 41, 35),
                edge: rgb(255, 245, 220, hc ? 0.34 : 0.14),
                ink: rgb(ink.r, ink.g, ink.b),
                ink2: rgb(ink.r, ink.g, ink.b, hc ? 0.84 : 0.64),
                ink3: rgb(ink.r, ink.g, ink.b, hc ? 0.70 : 0.44),
                rule: rgb(ink.r, ink.g, ink.b, hc ? 0.26 : 0.09),
                field: rgb(0, 0, 0, 0.20),
                fieldBorder: rgb(ink.r, ink.g, ink.b, hc ? 0.40 : 0.10),
                fieldFocus: rgb(232, 176, 74, 0.75),
                accent: rgb(232, 176, 74),
                primaryFill: rgb(240, 228, 186),
                primaryText: rgb(38, 33, 22),
                secondaryFill: rgb(ink.r, ink.g, ink.b, hc ? 0.18 : 0.09),
                secondaryHover: rgb(ink.r, ink.g, ink.b, hc ? 0.26 : 0.14),
                danger: rgb(240, 140, 116),
                isDark: true)
        } else {
            let ink = (r: 40.0, g: 34.0, b: 22.0)
            return HQPalette(
                paper: rgb(249, 242, 216),
                edge: rgb(110, 84, 20, hc ? 0.45 : 0.16),
                ink: rgb(ink.r, ink.g, ink.b),
                ink2: rgb(ink.r, ink.g, ink.b, hc ? 0.84 : 0.62),
                ink3: rgb(ink.r, ink.g, ink.b, hc ? 0.70 : 0.45),
                rule: rgb(110, 84, 20, hc ? 0.34 : 0.13),
                field: rgb(255, 255, 255, 0.62),
                fieldBorder: rgb(110, 84, 20, hc ? 0.50 : 0.16),
                fieldFocus: rgb(176, 112, 10, 0.70),
                accent: rgb(190, 122, 12),
                primaryFill: rgb(44, 38, 26),
                primaryText: rgb(250, 244, 222),
                secondaryFill: rgb(110, 84, 20, hc ? 0.20 : 0.09),
                secondaryHover: rgb(110, 84, 20, hc ? 0.28 : 0.14),
                danger: rgb(166, 58, 36),
                isDark: false)
        }
    }
}

private struct HQPaletteKey: EnvironmentKey {
    static let defaultValue = HQPalette.make(dark: true, highContrast: false)
}

extension EnvironmentValues {
    var hqPalette: HQPalette {
        get { self[HQPaletteKey.self] }
        set { self[HQPaletteKey.self] = newValue }
    }
}

struct HQPaletteProvider<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder var content: Content
    var body: some View {
        content.environment(\.hqPalette, HQPalette.make(dark: scheme == .dark, highContrast: contrast == .increased))
    }
}

enum HQNoteFont {
    static let status = Font.system(size: 11, weight: .medium)
    static let title = Font.system(size: 15, weight: .semibold)
    static let label = Font.system(size: 11, weight: .semibold)
    static let body = Font.system(size: 13, weight: .regular)
    static let quiet = Font.system(size: 12, weight: .regular)
    static let button = Font.system(size: 13, weight: .medium)
}

enum HQNoteMetrics {
    static let pad: CGFloat = 16
    static let radius: CGFloat = 18
}

struct HQNoteButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, plain }
    var kind: Kind = .secondary
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        HQNoteButtonBody(configuration: configuration, kind: kind, compact: compact)
    }
}

private struct HQNoteButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: HQNoteButtonStyle.Kind
    let compact: Bool
    @Environment(\.hqPalette) private var p
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    var body: some View {
        configuration.label
            .font(compact ? .system(size: 11, weight: .semibold) : kind == .primary ? .system(size: 13, weight: .semibold) : HQNoteFont.button)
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
        case .primary: return p.primaryText
        case .secondary: return p.ink
        case .plain: return hover ? p.ink : p.ink2
        }
    }

    private var fill: Color {
        let pressed = configuration.isPressed
        switch kind {
        case .primary: return p.primaryFill.opacity(pressed ? 0.78 : (hover ? 0.9 : 1))
        case .secondary: return pressed ? p.secondaryHover.opacity(1.4) : (hover ? p.secondaryHover : p.secondaryFill)
        case .plain: return pressed ? p.secondaryHover : (hover ? p.secondaryFill : .clear)
        }
    }
}

struct HQSparkleLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 9, weight: .semibold))
            configuration.title
        }
    }
}

struct HQHairline: View {
    @Environment(\.hqPalette) private var p
    @Environment(\.displayScale) private var scale
    var body: some View {
        Rectangle().fill(p.rule).frame(height: 1 / max(scale, 1))
    }
}

struct HQFieldBox<Content: View>: View {
    var focused: Bool
    @ViewBuilder var content: Content
    @Environment(\.hqPalette) private var p

    var body: some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.field))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(focused ? p.fieldFocus : p.fieldBorder, lineWidth: focused ? 1.5 : 1)
            )
            .animation(.easeOut(duration: 0.12), value: focused)
    }
}

struct HQErrorLine: View {
    let text: String
    @Environment(\.hqPalette) private var p
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11))
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .foregroundStyle(p.danger)
    }
}
