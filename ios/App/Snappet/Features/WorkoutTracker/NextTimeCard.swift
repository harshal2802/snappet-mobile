import SwiftUI

/// **"Next time"** on the finish screen (prompt 344): for each routine block whose target was met, the app
/// SUGGESTS the next step and asks — "Go to 0:35" (or the stretch, "0:40") / "Keep 0:30". Nothing changes
/// unless a button is tapped; a block that was missed is listed as staying where it is.
///
/// The reading of the session is the pure `SetProgression.review`; this view only shows it and reports the
/// answer. The host writes an accepted step into the saved routine.
struct NextTimeCard: View {
    let review: SetProgression.Review
    /// The person chose `value` as the block's target for next time.
    let onAccept: (SetProgression.Suggestion, Double) -> Void

    private enum Answer: Equatable {
        case goTo(Double)
        case keep
    }
    @State private var answers: [UUID: Answer] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Next time", systemImage: "arrow.up.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(SnappetColor.ink)
            ForEach(review.bumps) { suggestion in
                bumpRow(suggestion)
            }
            ForEach(review.stays) { stay in
                VStack(alignment: .leading, spacing: 2) {
                    Text(stay.name).font(.system(size: 15, weight: .medium)).foregroundStyle(SnappetColor.ink)
                    Text(stay.text).snappetDetail()
                }
                .accessibilityIdentifier("nextTime.stay")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .snappetPanel()
        .accessibilityElement(children: .contain)   // keeps the children's own identifiers
        .accessibilityIdentifier("nextTime.card")
    }

    @ViewBuilder
    private func bumpRow(_ suggestion: SetProgression.Suggestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.name).font(.system(size: 15, weight: .medium)).foregroundStyle(SnappetColor.ink)
                Text(detail(suggestion)).snappetDetail()
            }
            switch answers[suggestion.id] {
            case .goTo(let value):
                Label("Next time: \(suggestion.format(value))", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(SnappetColor.perfFresh)
                    .accessibilityIdentifier("nextTime.accepted")
            case .keep:
                Text("Staying at \(suggestion.format(suggestion.current)).")
                    .font(.system(size: 14))
                    .foregroundStyle(SnappetColor.textSecondary)
                    .accessibilityIdentifier("nextTime.kept")
            case nil:
                HStack(spacing: 8) {
                    choice("Go to \(suggestion.format(suggestion.next))", id: "nextTime.go", primary: true) {
                        answer(suggestion, .goTo(suggestion.next))
                    }
                    if let stretch = suggestion.stretch {
                        choice(suggestion.format(stretch), id: "nextTime.stretch", primary: false) {
                            answer(suggestion, .goTo(stretch))
                        }
                    }
                    choice("Keep \(suggestion.format(suggestion.current))", id: "nextTime.keep", primary: false) {
                        answer(suggestion, .keep)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nextTime.bump")
    }

    /// "You held 0:30 on all 3 sets." plus the best so far for a weight.
    private func detail(_ suggestion: SetProgression.Suggestion) -> String {
        guard let best = suggestion.best, best > suggestion.current else { return suggestion.reason }
        return "\(suggestion.reason) Best so far: \(suggestion.format(best))."
    }

    private func answer(_ suggestion: SetProgression.Suggestion, _ answer: Answer) {
        answers[suggestion.id] = answer
        if case .goTo(let value) = answer { onAccept(suggestion, value) }
        Haptics.tap()
    }

    private func choice(_ title: String, id: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: primary ? .semibold : .regular))
                .foregroundStyle(primary ? SnappetColor.onBrand : SnappetColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(primary ? SnappetColor.brand : Color.clear, in: Capsule())
                .overlay(Capsule().strokeBorder(primary ? Color.clear : SnappetColor.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
