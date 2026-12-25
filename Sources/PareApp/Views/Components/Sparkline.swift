import PareCore
import SwiftUI

/// The last readings as one line ending in a dot: newest at the right edge, a gap where a reading is missing.
struct Sparkline: View {
    let points: [Double?]
    /// The value at the top edge; the bottom edge is zero.
    let upperBound: Double
    let color: Color

    var body: some View {
        SparklineShape(points: points, upperBound: upperBound)
            .stroke(color, style: StrokeStyle(lineWidth: SparklineShape.lineWidth, lineCap: .round, lineJoin: .round))
            .accessibilityHidden(true)
    }
}

/// A `Shape` without animatable data, so a new sample snaps.
struct SparklineShape: Shape {
    static let lineWidth: CGFloat = 1.5
    private static let dotRadius: CGFloat = 1.25
    /// Keeps the stroke and the dot inside the frame.
    static let inset = dotRadius + lineWidth / 2

    let points: [Double?]
    let upperBound: Double

    func path(in rect: CGRect) -> Path {
        let runs = SparklineGeometry.runs(points, upperBound: upperBound, in: rect.insetBy(dx: Self.inset, dy: Self.inset))
        return Path { path in
            for run in runs {
                path.move(to: run[0])
                // A lone reading becomes a dot: a line of no length with round caps.
                path.addLines(run.count == 1 ? [run[0], run[0]] : run)
            }
            guard let newest = points.last, newest != nil, let end = runs.last?.last else { return }
            path.addEllipse(in: CGRect(origin: end, size: .zero).insetBy(dx: -Self.dotRadius, dy: -Self.dotRadius))
        }
    }
}

/// A dashed level across a sparkline with the same `upperBound`.
struct SparklineLimitLine: Shape {
    let value: Double
    let upperBound: Double

    func path(in rect: CGRect) -> Path {
        let y = SparklineGeometry.level(value, upperBound: upperBound, in: rect.insetBy(dx: 0, dy: SparklineShape.inset))
        return Path { path in
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
    }
}

enum SparklineGeometry {
    /// One list of points per unbroken run of readings. Few readings keep their spacing and leave the left side empty.
    static func runs(
        _ points: [Double?], upperBound: Double, capacity: Int = VitalsHistory.capacity, in rect: CGRect
    ) -> [[CGPoint]] {
        guard upperBound > 0, upperBound.isFinite, capacity > 1, rect.width > 0, rect.height > 0 else { return [] }
        let shown = Array(points.suffix(capacity))
        let step = rect.width / CGFloat(capacity - 1)
        let placed = shown.enumerated().map { offset, value -> CGPoint? in
            guard let value, value.isFinite else { return nil }
            return CGPoint(
                x: rect.maxX - CGFloat(shown.count - 1 - offset) * step,
                y: level(value, upperBound: upperBound, in: rect)
            )
        }
        return placed.split(separator: nil).map { $0.compactMap { $0 } }
    }

    /// Height of `value`, held inside the frame.
    static func level(_ value: Double, upperBound: Double, in rect: CGRect) -> CGFloat {
        guard upperBound > 0 else { return rect.maxY }
        return rect.maxY - CGFloat(min(max(value / upperBound, 0), 1)) * rect.height
    }
}
