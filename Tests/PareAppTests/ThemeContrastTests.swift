import AppKit
import XCTest
@testable import PareApp

final class ThemeContrastTests: XCTestCase {

    // MARK: - WCAG formula sanity

    func testContrastRatioBlackWhiteIsTwentyOne() {
        XCTAssertEqual(WCAG.contrastRatio(RGBA(0x000000), RGBA(0xFFFFFF)), 21, accuracy: 0.01)
    }

    func testContrastRatioIsSymmetric() {
        let a = RGBA(0x5CC8BC)
        let b = RGBA(0x0D1520)
        XCTAssertEqual(WCAG.contrastRatio(a, b), WCAG.contrastRatio(b, a), accuracy: 0.0001)
    }

    // MARK: - Palette pairs, both modes

    private struct Pair {
        let name: String
        let text: KeyPath<ThemeSwatchTable, ThemeSwatch>
        let groundName: String
        let ground: KeyPath<ThemeSwatchTable, ThemeSwatch>
    }

    /// Bundles the swatches under test so the table below can address them by key path.
    private struct ThemeSwatchTable {
        let base = AppTheme.Swatch.base
        let panel = AppTheme.Swatch.panel
        let panelSecondary = AppTheme.Swatch.panelSecondary
        let textPrimary = AppTheme.Swatch.textPrimary
        let textSecondary = AppTheme.Swatch.textSecondary
        let textTertiary = AppTheme.Swatch.textTertiary
        let accentText = AppTheme.Swatch.accent
        let success = AppTheme.Swatch.success
        let warning = AppTheme.Swatch.warning
        let review = AppTheme.Swatch.review
        let warmText = AppTheme.Swatch.warmText
    }

    private let table = ThemeSwatchTable()

    private let pairs: [Pair] = {
        let grounds: [(String, KeyPath<ThemeSwatchTable, ThemeSwatch>)] = [
            ("base", \.base), ("panel", \.panel), ("panelSecondary", \.panelSecondary)
        ]
        let texts: [(String, KeyPath<ThemeSwatchTable, ThemeSwatch>)] = [
            ("textPrimary", \.textPrimary),
            ("textSecondary", \.textSecondary),
            ("textTertiary", \.textTertiary),
            ("accentText", \.accentText),
            ("success", \.success),
            ("warning", \.warning),
            ("review", \.review),
            ("warmText", \.warmText)
        ]
        return texts.flatMap { name, text in
            grounds.map { groundName, ground in Pair(name: name, text: text, groundName: groundName, ground: ground) }
        }
    }()

    func testEveryTextTokenMeetsBodyContrastInBothModes() {
        for pair in pairs {
            let text = table[keyPath: pair.text]
            let ground = table[keyPath: pair.ground]

            let darkRatio = WCAG.contrastRatio(text.dark, ground.dark)
            XCTAssertGreaterThanOrEqual(
                darkRatio, 4.5,
                "\(pair.name) on \(pair.groundName) fails in dark mode: \(darkRatio)"
            )

            let lightRatio = WCAG.contrastRatio(text.light, ground.light)
            XCTAssertGreaterThanOrEqual(
                lightRatio, 4.5,
                "\(pair.name) on \(pair.groundName) fails in light mode: \(lightRatio)"
            )
        }
    }

    /// List rows and hovered rows put a translucent fill between the ground and their small text.
    func testQuietTextStaysReadableOnRowFills() {
        let fill = AppTheme.Swatch.fillSubtle
        for (name, text) in [("textSecondary", table.textSecondary), ("textTertiary", table.textTertiary)] {
            for (groundName, ground) in [("base", table.base), ("panel", table.panel), ("panelSecondary", table.panelSecondary)] {
                let dark = WCAG.contrastRatio(text.dark, Self.composite(fill.dark, over: ground.dark))
                let light = WCAG.contrastRatio(text.light, Self.composite(fill.light, over: ground.light))
                XCTAssertGreaterThanOrEqual(dark, 4.5, "\(name) on a row over \(groundName), dark")
                XCTAssertGreaterThanOrEqual(light, 4.5, "\(name) on a row over \(groundName), light")
            }
        }
    }

    /// Sidebar marks are graphics (3:1), drawn on the opaque sidebar under its brand gradient; the top stop is the tightest.
    func testSidebarMarksAreReadableOnPlainHoveredAndSelectedRows() {
        let symbols: [SidebarMark.Symbol] = [.ring(percent: 40), .needsAnswer, .done, .doneWithProblems]
        let accent = AppTheme.Swatch.accent
        let hover = AppTheme.Swatch.fillSubtle
        let sides: [(String, KeyPath<ThemeSwatch, RGBA>)] = [("light", \.light), ("dark", \.dark)]
        for (mode, side) in sides {
            let tint = accent[keyPath: side]
            let plain = Self.composite(RGBA(tint.hex, alpha: 0.18), over: AppTheme.Swatch.sidebar[keyPath: side])
            let grounds = [
                ("plain", plain),
                ("hovered", Self.composite(hover[keyPath: side], over: plain)),
                ("selected", Self.composite(RGBA(tint.hex, alpha: 0.14), over: plain)),
            ]
            for symbol in symbols {
                guard let swatch = symbol.swatch else { return XCTFail("\(symbol) has no color") }
                XCTAssertNotEqual(swatch.light.hex, AppTheme.Swatch.warm.light.hex, "\(symbol) is apricot")
                XCTAssertNotEqual(swatch.dark.hex, AppTheme.Swatch.warm.dark.hex, "\(symbol) is apricot")
                for (name, ground) in grounds {
                    let ratio = WCAG.contrastRatio(swatch[keyPath: side], ground)
                    XCTAssertGreaterThanOrEqual(ratio, 3.0, "\(symbol) on a \(name) row, \(mode): \(ratio)")
                }
            }
            // The still arc that replaces the system spinner in snapshots.
            for (name, ground) in grounds {
                let ratio = WCAG.contrastRatio(AppTheme.Swatch.textSecondary[keyPath: side], ground)
                XCTAssertGreaterThanOrEqual(ratio, 3.0, "spinner stand-in on a \(name) row, \(mode): \(ratio)")
            }
        }
        XCTAssertNil(SidebarMark.Symbol.spinner.swatch)
    }

    /// The health card, plain and tinted, over the top half of the page ground; lines and symbols are graphics (3:1).
    func testHealthCardIsReadablePlainAndTinted() {
        let texts = [
            ("textPrimary", AppTheme.Swatch.textPrimary), ("textSecondary", AppTheme.Swatch.textSecondary),
            ("textTertiary", AppTheme.Swatch.textTertiary), ("Heavy", AppTheme.Swatch.warning)
        ]
        let sides: [(String, KeyPath<ThemeSwatch, RGBA>)] = [("light", \.light), ("dark", \.dark)]
        for severity in [SystemHealth.Severity.unknown, .normal, .notice, .warning, .critical] {
            for (mode, side) in sides {
                for base in [AppTheme.Swatch.base, AppTheme.Swatch.panelSecondary] {
                    let card = Self.composite(AppTheme.Swatch.cardFill[keyPath: side], over: base[keyPath: side])
                    let ground = HealthStyle.wash(severity).map { Self.composite($0[keyPath: side], over: card) } ?? card
                    // "Critical" appears only on a critical card.
                    let critical = severity == .critical ? [("Critical", AppTheme.Swatch.review)] : []
                    for (name, text) in texts + critical {
                        let ratio = WCAG.contrastRatio(text[keyPath: side], ground)
                        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name) on a \(severity) card, \(mode): \(ratio)")
                    }
                    for graphic in [AppTheme.Swatch.accent, HealthStyle.swatch(severity)] {
                        XCTAssertGreaterThanOrEqual(WCAG.contrastRatio(graphic[keyPath: side], ground), 3.0, "\(severity), \(mode)")
                    }
                }
            }
        }
    }

    /// Process rows on the list card, at rest, under the pointer and ticked; bars, dots and symbols are graphics (3:1).
    func testProcessRowsAreReadableAtRestHoveredAndTicked() {
        let swatch = AppTheme.Swatch.self
        let texts = [("name", swatch.textPrimary), ("project", swatch.textSecondary), ("state", swatch.textTertiary)]
        // The count and the buttons sit on a control fill of their own.
        let onControl = [("count", swatch.textSecondary), ("Open in Paseo", swatch.accent), ("Quit", swatch.textPrimary)]
        let sides: [(String, KeyPath<ThemeSwatch, RGBA>)] = [("light", \.light), ("dark", \.dark)]
        for (mode, side) in sides {
            for base in [swatch.base, swatch.panelSecondary] {
                let card = Self.composite(swatch.cardFill[keyPath: side], over: base[keyPath: side])
                let grounds = [
                    ("resting", card, false),
                    ("hovered", Self.composite(swatch.fillSubtle[keyPath: side], over: card), false),
                    ("ticked", Self.composite(ProcessRowStyle.tickedWash[keyPath: side], over: card), true)
                ]
                for (row, ground, isTicked) in grounds {
                    let control = Self.composite(swatch.fillControl[keyPath: side], over: ground)
                    let memory = [("memory", isTicked ? swatch.warmText : swatch.textPrimary)]
                    for (name, text) in texts + memory {
                        let ratio = WCAG.contrastRatio(text[keyPath: side], ground)
                        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name) on a \(row) row, \(mode): \(ratio)")
                    }
                    for (name, text) in onControl {
                        let ratio = WCAG.contrastRatio(text[keyPath: side], control)
                        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name) on a \(row) row, \(mode): \(ratio)")
                    }
                    let bars = [
                        ProcessRowStyle.memoryBar(isTicked: isTicked), ProcessRowStyle.cpuBar(isHot: false), ProcessRowStyle.cpuBar(isHot: true)
                    ]
                    for bar in bars {
                        XCTAssertGreaterThanOrEqual(WCAG.contrastRatio(bar[keyPath: side], control), 3.0, "bar on a \(row) row, \(mode)")
                    }
                    for graphic in [swatch.success, swatch.accent, swatch.textTertiary, ProcessRowStyle.focusRing] {
                        XCTAssertGreaterThanOrEqual(WCAG.contrastRatio(graphic[keyPath: side], ground), 3.0, "mark on a \(row) row, \(mode)")
                    }
                }
            }
        }
    }

    /// The quit bar plain and in the review tint of a force quit; its border and symbols are graphics (3:1).
    func testQuitBarIsReadablePlainAndTinted() {
        let swatch = AppTheme.Swatch.self
        let texts = [
            ("title", swatch.textPrimary), ("detail", swatch.textSecondary), ("note", swatch.warning), ("amount", swatch.warmText)
        ]
        let sides: [(String, KeyPath<ThemeSwatch, RGBA>)] = [("light", \.light), ("dark", \.dark)]
        for (mode, side) in sides {
            let panel = swatch.panel[keyPath: side]
            let wash = RGBA(swatch.review[keyPath: side].hex, alpha: FloatingBarStyle.washOpacity)
            for (name, ground) in [("plain", panel), ("force quit", Self.composite(wash, over: panel))] {
                for (text, color) in texts {
                    let ratio = WCAG.contrastRatio(color[keyPath: side], ground)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(text) on the \(name) bar, \(mode): \(ratio)")
                }
                for tone in [ProcessQuitBarModel.Tone.success, .warning, .review] {
                    let ratio = WCAG.contrastRatio(ProcessQuitBarStyle.swatch(tone)[keyPath: side], ground)
                    XCTAssertGreaterThanOrEqual(ratio, 3.0, "\(tone) on the \(name) bar, \(mode): \(ratio)")
                }
            }
        }
    }

    func testOnlyATickedRowIsApricotAndOnlyAHotBarWarns() {
        XCTAssertEqual(ProcessRowStyle.memoryBar(isTicked: false).light, AppTheme.Swatch.accent.light)
        XCTAssertEqual(ProcessRowStyle.memoryBar(isTicked: true).light, AppTheme.Swatch.warmText.light)
        XCTAssertEqual(ProcessRowStyle.cpuBar(isHot: false).light, AppTheme.Swatch.textTertiary.light)
        XCTAssertEqual(ProcessRowStyle.cpuBar(isHot: true).light, AppTheme.Swatch.warning.light)
    }

    func testHealthCardTintsOnlyWarningsAndLinesTakeTheirTagColour() {
        XCTAssertNil(HealthStyle.wash(.unknown))
        XCTAssertNil(HealthStyle.wash(.normal))
        XCTAssertNil(HealthStyle.wash(.notice))
        XCTAssertNotNil(HealthStyle.wash(.warning))
        XCTAssertNotNil(HealthStyle.wash(.critical))
        let heavy = SystemHealth.Tag(text: "Heavy", severity: .notice)
        let critical = SystemHealth.Tag(text: "Critical", severity: .critical)
        XCTAssertEqual(HealthStyle.trendSwatch(nil).light, AppTheme.Swatch.accent.light)
        XCTAssertEqual(HealthStyle.trendSwatch(heavy).light, AppTheme.Swatch.warning.light)
        XCTAssertEqual(HealthStyle.trendSwatch(critical).light, AppTheme.Swatch.review.light)
    }

    private static func composite(_ top: RGBA, over ground: RGBA) -> RGBA {
        func channel(_ top: Double, _ ground: Double, _ alpha: Double) -> UInt32 {
            UInt32((255 * (top * alpha + ground * (1 - alpha))).rounded())
        }
        return RGBA(
            channel(top.red, ground.red, top.alpha) << 16
                | channel(top.green, ground.green, top.alpha) << 8
                | channel(top.blue, ground.blue, top.alpha)
        )
    }

    /// Opacity on a text color undoes the ratios checked above; `textTertiary` is the quietest text allowed.
    func testNoViewFadesATextColor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources/PareApp")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50)
        let faded = #"text(Primary|Secondary|Tertiary)\.opacity\(|foregroundStyle\(\.(secondary|tertiary|quaternary)"#
        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.range(of: faded, options: .regularExpression) != nil {
                XCTFail("\(file.lastPathComponent):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
    }

    func testOnAccentMeetsContrastAgainstAccentInBothModes() {
        let onAccent = AppTheme.Swatch.onAccent
        let accent = AppTheme.Swatch.accent

        XCTAssertGreaterThanOrEqual(WCAG.contrastRatio(onAccent.dark, accent.dark), 4.5)
        XCTAssertGreaterThanOrEqual(WCAG.contrastRatio(onAccent.light, accent.light), 4.5)
    }

    func testOnAccentMeetsLargeTextContrastOnBothCTAStopsInBothModes() {
        let onAccent = AppTheme.Swatch.onAccent
        for stop in [AppTheme.Swatch.ctaTop, AppTheme.Swatch.ctaBottom] {
            XCTAssertGreaterThanOrEqual(WCAG.contrastRatio(onAccent.dark, stop.dark), 3.0)
            XCTAssertGreaterThanOrEqual(WCAG.contrastRatio(onAccent.light, stop.light), 3.0)
        }
    }

    func testReclaimableArcIsDistinguishableFromUsedArcAndTrack() {
        // Apricot must separate from seafoam and the panel so the reclaimable share reads without a legend.
        let warm = AppTheme.Swatch.warm
        let panel = AppTheme.Swatch.panel
        XCTAssertGreaterThanOrEqual(WCAG.contrastRatio(warm.dark, panel.dark), 3.0)
        XCTAssertNotEqual(warm.light.hex, AppTheme.Swatch.accentBright.light.hex)
        XCTAssertNotEqual(warm.dark.hex, AppTheme.Swatch.accentBright.dark.hex)
    }

    // MARK: - Dynamic NSColor resolution

    func testSwatchResolvesDifferentComponentsPerAppearance() throws {
        let swatch = AppTheme.Swatch.textPrimary
        var lightComponents: (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        var darkComponents: (CGFloat, CGFloat, CGFloat) = (0, 0, 0)

        let aqua = try XCTUnwrap(NSAppearance(named: .aqua))
        let darkAqua = try XCTUnwrap(NSAppearance(named: .darkAqua))

        aqua.performAsCurrentDrawingAppearance {
            let resolved = swatch.nsColor.usingColorSpace(.sRGB)!
            lightComponents = (resolved.redComponent, resolved.greenComponent, resolved.blueComponent)
        }
        darkAqua.performAsCurrentDrawingAppearance {
            let resolved = swatch.nsColor.usingColorSpace(.sRGB)!
            darkComponents = (resolved.redComponent, resolved.greenComponent, resolved.blueComponent)
        }

        XCTAssertTrue(lightComponents != darkComponents)
    }
}
