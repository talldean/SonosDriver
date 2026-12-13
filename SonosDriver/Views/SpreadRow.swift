import SwiftUI

/// A row that gives each item its natural width plus an equal share of the room left over,
/// so the items fill the row edge to edge without cutting any name short (the Source filter,
/// Dean, 2.94). Its ideal width is the items' natural widths added up, so inside ViewThatFits
/// it's picked only when everything fits.
struct SpreadRow: Layout {
    var spacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let natural = naturalWidth(sizes)
        let height = sizes.map(\.height).max() ?? 0
        guard let width = proposal.width, width.isFinite else { return CGSize(width: natural, height: height) }
        return CGSize(width: max(natural, width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let extra = max(0, bounds.width - naturalWidth(sizes)) / CGFloat(max(1, subviews.count))
        var x = bounds.minX
        for (i, subview) in subviews.enumerated() {
            let width = sizes[i].width + extra
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }

    private func naturalWidth(_ sizes: [CGSize]) -> CGFloat {
        sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, sizes.count - 1))
    }
}
