import SwiftUI

/// **Routine focus mode** (prompt 343): the player's other shell. One drill fills the screen — "Drill 2 of 5",
/// its name, and its hero (the inline hold timer, the strength card, the rest ring, …) — with no rail of
/// exercise tabs, no dock, no media shelf and no ledger. "Normal view" hands back to the pager to adjust
/// things; ‹ › step between drills; "Order & sets" opens the quick edit.
/// Under the hero the player adds the pager's "Record a set" button (prompt 348), so a set can be filmed here.
///
/// The hero is the player's own (`FreeformPlayerView.focusHero`), so every discipline logs exactly as it does
/// on the pager and through the same funnel. This view is chrome only; which drill is in focus and when focus
/// moves on are the pure `RoutineFocus`.
struct RoutineFocusShell<Hero: View>: View {
    let routineName: String
    let startedAt: Date
    let drillName: String
    let position: RoutineFocus.Position
    /// The next unfinished drill after this one ("Then: Backhand bounce"); `nil` when this is the last.
    let thenName: String?
    let onNormalView: () -> Void
    let onFinish: () -> Void
    let onEdit: () -> Void
    /// Step to another drill (‹ ›).
    let onStep: (UUID) -> Void
    @ViewBuilder let hero: () -> Hero

    var body: some View {
        ZStack {
            SnappetColor.paper.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                ScrollView {
                    VStack(spacing: 22) {
                        header
                        hero()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 24)
                }
                bottomBar
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        }
    }

    // MARK: - Top bar (Normal view · routine + elapsed · Finish)

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: onNormalView) {
                Label("Normal view", systemImage: "rectangle.grid.1x2")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .pagerOutline()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("focus.exit")
            Spacer(minLength: 4)
            VStack(spacing: 1) {
                Text(routineName)
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(SnappetColor.textSecondary)
                    .accessibilityIdentifier("focus.elapsed")
            }
            Spacer(minLength: 4)
            Button(action: onFinish) {
                Text("Finish")
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .pagerOutline()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("focus.finish")
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .pagerGlass(cornerRadius: 24)
    }

    // MARK: - Header (Drill 2 of 5 · progress · name)

    private var header: some View {
        VStack(spacing: 10) {
            Text("Drill \(position.index) of \(position.count)")
                .snappetLabel()
                .accessibilityIdentifier("focus.position")
            PlanSegmentsView(done: position.doneCount, planned: position.count)
            Text(drillName)
                .font(.system(size: 32, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .accessibilityIdentifier("focus.drillName")
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Bottom bar (‹ · Then: … / Order & sets · ›)

    private var bottomBar: some View {
        HStack(spacing: 10) {
            stepButton("chevron.left", id: "focus.prev", label: "Previous drill", target: position.previousID)
            VStack(spacing: 4) {
                Text(thenName.map { "Then: \($0)" } ?? "Last drill")
                    .font(SnappetType.detail)
                    .foregroundStyle(SnappetColor.textSecondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("focus.then")
                Button(action: onEdit) {
                    Label("Order & sets", systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(SnappetColor.brand)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("focus.edit")
            }
            .frame(maxWidth: .infinity)
            stepButton("chevron.right", id: "focus.next", label: "Next drill", target: position.nextID)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .pagerGlass(cornerRadius: 24)
    }

    private func stepButton(_ symbol: String, id: String, label: String, target: UUID?) -> some View {
        Button {
            if let target { onStep(target) }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 38, height: 38)
                .background(SnappetColor.surfaceMuted, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(target == nil)
        .opacity(target == nil ? 0.35 : 1)
        .accessibilityIdentifier(id)
        .accessibilityLabel(label)
    }
}

/// The **order & sets** quick edit (prompt 343): each block with ↑ ↓ and a − / + set count, in one list.
/// Presented from a routine's detail (the saved routine) and from the live player (the running session, and
/// by default the routine it was started from). Staged locally; nothing is written until Save.
struct RoutineQuickEditSheet: View {
    let title: String
    /// The routine a running session was started from: shows "Also update “<name>”". `nil` hides the switch
    /// (the list IS the saved routine, or the session has no routine).
    let routineName: String?
    /// The edited rows, and whether the saved routine should take the same edit.
    let onSave: (_ rows: [RoutineQuickEdit.Row], _ alsoRoutine: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [RoutineQuickEdit.Row]
    @State private var alsoRoutine = true

    init(title: String, rows: [RoutineQuickEdit.Row], routineName: String? = nil,
         onSave: @escaping (_ rows: [RoutineQuickEdit.Row], _ alsoRoutine: Bool) -> Void) {
        self.title = title
        self.routineName = routineName
        self.onSave = onSave
        _rows = State(initialValue: rows)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        rowView(row, at: index)
                    }
                    .onMove { rows.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("Use the arrows to change the order, and − / + to change how many sets.")
                }
                if let routineName {
                    Section {
                        Toggle("Also update “\(routineName)”", isOn: $alsoRoutine)
                            .accessibilityIdentifier("quickEdit.alsoRoutine")
                    } footer: {
                        Text(alsoRoutine
                             ? "The saved routine gets the same order and set counts, for next time."
                             : "Only this workout changes. The saved routine stays as it is.")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("quickEdit.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(rows, routineName != nil && alsoRoutine)
                        dismiss()
                    }
                    .accessibilityIdentifier("quickEdit.save")
                }
            }
        }
    }

    private func rowView(_ row: RoutineQuickEdit.Row, at index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: row.symbol).font(.system(size: 14)).foregroundStyle(SnappetColor.ink)
                    .frame(width: 30, height: 30)
                    .background(SnappetColor.surfaceMuted, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(row.name)
                    .font(.system(size: 15, weight: .medium)).lineLimit(1)
                    .accessibilityIdentifier("quickEdit.name")
                Spacer(minLength: 4)
                arrow("chevron.up", id: "quickEdit.up", label: "Move \(row.name) up", enabled: index > 0) {
                    rows = RoutineQuickEdit.moved(rows, at: index, by: -1)
                }
                arrow("chevron.down", id: "quickEdit.down", label: "Move \(row.name) down",
                      enabled: index < rows.count - 1) {
                    rows = RoutineQuickEdit.moved(rows, at: index, by: 1)
                }
            }
            HStack(spacing: 12) {
                Text(row.countLabel)
                    .font(.system(size: 14).monospacedDigit())
                    .foregroundStyle(SnappetColor.textSecondary)
                    .accessibilityIdentifier("quickEdit.count")
                Spacer(minLength: 4)
                if row.setsEditable {
                    arrow("minus", id: "quickEdit.minus", label: "Fewer \(row.noun)s for \(row.name)",
                          enabled: row.sets > row.minSets) {
                        setSets(row.sets - 1, at: index)
                    }
                    arrow("plus", id: "quickEdit.plus", label: "More \(row.noun)s for \(row.name)",
                          enabled: row.sets < RoutineQuickEdit.maxSets) {
                        setSets(row.sets + 1, at: index)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func setSets(_ sets: Int, at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows[index].sets = RoutineQuickEdit.clamped(sets, for: rows[index])
    }

    /// A small round button. `.borderless`, so each one in a List row takes its own tap (a plain button in a
    /// row hands the tap to the whole row).
    private func arrow(_ symbol: String, id: String, label: String, enabled: Bool,
                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(SnappetColor.surfaceMuted, in: Circle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(SnappetColor.ink)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityIdentifier(id)
        .accessibilityLabel(label)
    }
}
