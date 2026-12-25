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
