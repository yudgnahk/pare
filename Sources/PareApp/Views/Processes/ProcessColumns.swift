import SwiftUI

/// Column widths shared by the header and every row, from the width of the list and the text scale.
struct ProcessColumns: Equatable {
    enum Density: Equatable {
        /// Both bars, buttons with words.
        case wide
        /// A short memory bar, buttons as icons.
        case narrow
        /// Names and numbers only, for the largest text sizes.
        case tight
    }

    /// List widths before scale; the first is also where the health card changes its layout.
    private static let wideFrom: CGFloat = 820
    private static let narrowFrom: CGFloat = 480
    /// Twelve characters of a name.
    private static let minNameWidth: CGFloat = 98
    private static let scrollerWidth: CGFloat = 16
    static let spacing = AppTheme.Spacing.md
    static let barSpacing = AppTheme.Spacing.sm
    static let nameSpacing: CGFloat = 6

    let density: Density
    let control: CGFloat
    let disclosure: CGFloat
    let icon: CGFloat?
    let memoryBar: CGFloat?
    let memoryText: CGFloat
    let cpuBar: CGFloat?
    let cpuText: CGFloat
    private let indentStep: CGFloat
    private let maxIndent: CGFloat

    init(listWidth: CGFloat, scale: DisplayScale) {
        density = listWidth >= scale.scaled(Self.wideFrom) ? .wide : listWidth >= scale.scaled(Self.narrowFrom) ? .narrow : .tight
        control = scale.scaled(18)
        disclosure = scale.space(14)
        icon = density == .tight ? nil : scale.scaled(20)
        memoryBar = density == .wide ? scale.scaled(110) : density == .narrow ? scale.scaled(56) : nil
        memoryText = scale.scaled(64)
        cpuBar = density == .wide ? scale.scaled(44) : nil
        cpuText = scale.scaled(46)
        indentStep = scale.space(density == .tight ? 9 : 18)
        let numbers = Self.width(bar: memoryBar, text: memoryText) + Self.width(bar: cpuBar, text: cpuText)
        let marks = control + disclosure + Self.nameSpacing + (icon.map { $0 + Self.nameSpacing } ?? 0)
        let gaps = 2 * AppTheme.Spacing.lg + 3 * Self.spacing + Self.scrollerWidth
        maxIndent = max(0, listWidth - numbers - marks - gaps - scale.scaled(Self.minNameWidth))
    }

    var memory: CGFloat { Self.width(bar: memoryBar, text: memoryText) }
    var cpu: CGFloat { Self.width(bar: cpuBar, text: cpuText) }

    /// Stops growing where a deep row would have no room left for its name.
    func indent(depth: Int) -> CGFloat {
        min(CGFloat(depth) * indentStep, maxIndent)
    }

    private static func width(bar: CGFloat?, text: CGFloat) -> CGFloat {
        text + (bar.map { $0 + barSpacing } ?? 0)
    }
}
