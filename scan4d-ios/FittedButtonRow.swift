import SwiftUI

// MARK: - Button labels that fit
//
// The app's rule for the words on a button: they stay on one line. A row of buttons too narrow
// for its words gives up the space between the buttons first; then the buttons stop being
// equally wide, so a short word lends room to a long one; only then does the text shrink, and
// never below `AppConstants.buttonLabelMinimumScale`. A word is never broken across lines.
//
// `fittedLabel()` is the rule for one label, `FittedButtonRow` for a row of equal buttons (the
// edit bars). A header whose buttons still do not fit moves them to a second row with
// `ViewThatFits` (the cluster card in StitchGraphView, the alignment bar in AlignmentOverlayView).

extension View {
    /// The words on a button: one line, shrinking (to no less than
    /// `AppConstants.buttonLabelMinimumScale`) when the button is too narrow for them.
    func fittedLabel() -> some View {
        lineLimit(1).minimumScaleFactor(AppConstants.buttonLabelMinimumScale)
    }
}

/// The widths and spacing a row of buttons gets. Pure, so the order of what gives way is tested
/// without a screen (FittedRowTests).
nonisolated enum FittedRow {
    struct Fit: Equatable {
        /// One width per button, in order.
        var widths: [CGFloat]
        /// The space between neighbours.
        var spacing: CGFloat
    }

    /// - Parameters:
    ///   - ideal: the width each button needs to show its words in full, padding included.
    ///   - available: the row's width.
    ///   - spacing: the space between buttons when there is room.
    ///   - minSpacing: the least space between buttons.
    static func fit(ideal: [CGFloat], available: CGFloat, spacing: CGFloat, minSpacing: CGFloat) -> Fit {
        guard ideal.count > 1 else {
            return Fit(widths: ideal.isEmpty ? [] : [max(available, 0)], spacing: spacing)
        }
        let count = CGFloat(ideal.count)
        let gaps = count - 1
        let widest = ideal.max() ?? 0

        // Equal widths, at the spacing asked for or as much of it as the widest words leave.
        let equalSpacing = min(spacing, (available - widest * count) / gaps)
        if equalSpacing >= minSpacing {
            let share = (available - equalSpacing * gaps) / count
            return Fit(widths: Array(repeating: share, count: ideal.count), spacing: equalSpacing)
        }

        // Unequal widths: every button what its own words need, the rest shared out evenly.
        let room = max(available - minSpacing * gaps, 0)
        let needed = ideal.reduce(0, +)
        if needed <= room {
            let extra = (room - needed) / count
            return Fit(widths: ideal.map { $0 + extra }, spacing: minSpacing)
        }

        // Too narrow for the words: every button gives up the same share, and its text shrinks.
        let factor = needed > 0 ? room / needed : 0
        return Fit(widths: ideal.map { $0 * factor }, spacing: minSpacing)
    }
}

/// A row of buttons that share its width: equally while their words allow it (see `FittedRow`).
/// Give each button's label `.frame(maxWidth: .infinity)` so it fills the width it is handed,
/// and `fittedLabel()` so its words shrink as the last resort.
nonisolated struct FittedButtonRow: Layout {
    var spacing: CGFloat = 20
    var minSpacing: CGFloat = AppConstants.buttonRowMinimumSpacing

    private func ideal(_ subviews: Subviews) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(.unspecified).width }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let wanted = ideal(subviews)
        let natural = wanted.reduce(0, +) + spacing * CGFloat(max(subviews.count - 1, 0))
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? natural
        let fit = FittedRow.fit(ideal: wanted, available: width, spacing: spacing, minSpacing: minSpacing)
        let height = zip(subviews, fit.widths)
            .map { $0.sizeThatFits(ProposedViewSize(width: $1, height: proposal.height)).height }
            .max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let fit = FittedRow.fit(ideal: ideal(subviews), available: bounds.width,
                                spacing: spacing, minSpacing: minSpacing)
        var leading = bounds.minX
        for (subview, width) in zip(subviews, fit.widths) {
            subview.place(at: CGPoint(x: leading, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            leading += width + fit.spacing
        }
    }
}
