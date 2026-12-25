import SwiftUI

/// Left-to-right wrapping layout for toolbars whose button count changes.
struct FlowLayout: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 10
    var alignment: HorizontalAlignment = .trailing

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            let origin = CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY)
            subviews[index].place(at: origin, proposal: ProposedViewSize(frame.size))
        }
    }

    private struct Arrangement {
        var size: CGSize
        var frames: [CGRect]
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> Arrangement {
        let maxWidth = proposal.width ?? .infinity
        var frames: [CGRect] = []
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var lineStart = 0
        var totalWidth: CGFloat = 0

        func flushLine(endIndex: Int, lineWidth: CGFloat) {
            guard lineStart < endIndex else { return }
            let extra = inset(lineWidth: lineWidth, maxWidth: maxWidth)
            if extra > 0 {
                for i in lineStart..<endIndex {
                    frames[i].origin.x += extra
                }
            }
        }

        for (index, subview) in subviews.enumerated() {
            let ideal = subview.sizeThatFits(.unspecified)
            // Wider than a whole line: it has to shorten itself instead of leaving the layout.
            let size = ideal.width > maxWidth ? subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil)) : ideal
            if currentX > 0, currentX + size.width > maxWidth {
                flushLine(endIndex: index, lineWidth: currentX - spacing)
                currentX = 0
                currentY += lineHeight + lineSpacing
                lineHeight = 0
                lineStart = index
            }

            frames.append(CGRect(origin: CGPoint(x: currentX, y: currentY), size: size))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            totalWidth = max(totalWidth, currentX - spacing)
        }

        flushLine(endIndex: subviews.count, lineWidth: max(0, currentX - spacing))

        let height = currentY + lineHeight
        let width = maxWidth.isFinite ? min(maxWidth, max(totalWidth, 0)) : totalWidth
        return Arrangement(size: CGSize(width: width, height: height), frames: frames)
    }

    /// Space left of a line that is narrower than the layout.
    private func inset(lineWidth: CGFloat, maxWidth: CGFloat) -> CGFloat {
        guard maxWidth.isFinite, maxWidth < .greatestFiniteMagnitude else { return 0 }
        if alignment == .trailing { return max(0, maxWidth - lineWidth) }
        if alignment == .center { return max(0, (maxWidth - lineWidth) / 2) }
        return 0
    }
}
