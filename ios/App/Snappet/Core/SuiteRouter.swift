import SwiftUI

/// The shell's top-level tabs. Lives beside `SuiteRouter` (not on `ShellTabs`) so anything that
/// routes — Home cards, and later QR deep links (#75) / App Intents (#81) — can target a tab.
// `clips` (prompt 82) is the video/photo-first feed tab; `feed` backs the "Recap" tab (session cards).
enum SuiteTab: Hashable { case home, clips, feed, apps }

/// Shared programmatic navigation for the whole suite shell (#71): the selected top-level tab
/// plus the App Library `NavigationStack`'s path.
///
/// Owned by `RootShell` and injected shell-wide via `.environment`, so surfaces *outside* the
/// Apps tab (the Home dashboard today; a `.onOpenURL` / App-Intent entry tomorrow) can route into
/// any module. Mini-apps are pushed into the App Library's stack and must not nest their own, so
/// to navigate they push values onto this shared path. Using plain `Button`s that
/// `push(_:)` — rather than `NavigationLink(value:)` rows in a `List` — keeps every row a real,
/// reliably hittable control: SwiftUI exposes List `NavigationLink` rows without a button trait, so
/// UI tests can't activate them, whereas Buttons they can.
@MainActor
@Observable
final class SuiteRouter {
    var tab: SuiteTab
    var path = NavigationPath() {
        didSet { if path.isEmpty { rootModule = nil } }
    }
    /// The mini-app at the bottom of the Apps stack, nil at the App Library (prompt 282). Lets a link
    /// tell "already in that app" from "somewhere else" without replacing the stack to find out.
    private(set) var rootModule: String?

    /// One-shot deep-link intent (#71 review fix): Home's "Resume <routine>" card sets this before
    /// `open(module:)`, and `WorkoutHomeView` consumes it in `.task` — re-opening the full-screen
    /// player via its existing `resume(_:)` path (the player is a `fullScreenCover` on the view's
    /// local state, so a pushed route alone lands on the dashboard with the player closed).
    /// Self-clearing on consume; a no-op when no active session exists.
    var pendingWorkoutResume = false
    /// The Gym Tracker's live player is presented (prompt 265, F15). Set by `WorkoutHomeView` from its `playing`; the
    /// shell reads it so the Live Activity's tap doesn't replace the stack under an open player. `open(module:)`
    /// clears it: replacing the stack takes the player down.
    var workoutPlayerOpen = false

    /// One-shot "start this routine" intent (prompt 136, the `pendingWorkoutResume` pattern): a
    /// scheduled-routine notification's Start now (and Habits' linked Start, 137) sets this before
    /// `open(module: "workout-log")`; `WorkoutHomeView` consumes it through its normal start path (so an
    /// already-running workout still gets the resume/replace choice). Self-clearing on consume.
    var pendingRoutineStart: UUID?
    /// One-shot "land on the Routines section" (a tapped schedule reminder — the Up next card lives there).
    var pendingShowRoutines = false
    /// Open the Gym Tracker's History narrowed to a date window (Home's week card / a day's bar, prompt 212).
    var pendingHistoryRange: HistoryDateRange?
    /// One-shot "Log it now" from an Activity page (Library L2, prompt 184): the entity to log. `WorkoutHomeView`
    /// adds it to the running session (resuming the player) or starts a Quick Session with it. Self-clearing.
    var pendingQuickLog: SessionExercise?
    /// One-shot "start a blank Quick Session" (prompt 199 — Shortcuts / Siri / `snappet://quick`).
    var pendingQuickStart = false
    /// One-shot "finish the running workout" (prompt 199 — Shortcuts / Siri / `snappet://finish`).
    var pendingFinishSession = false
    /// A Snappet link an in-app scanner read that ISN'T its own kind (a routine code in the climb scanner) — the shell
    /// routes it like a tapped link (prompt 201).
    var pendingLink: URL?

    /// One-shot QR/URL deep-link intent (#75, the `pendingWorkoutResume` pattern): the shell's
    /// `onOpenURL` sets this before `open(module: "kilter")`, and `KilterRootView` consumes it on
    /// appear/change — the shell can't push `KilterClimbRoute` itself because the climb push needs
    /// the root's `navigationDestination` + catalog lookup (installed? which angles?) to land
    /// gracefully when the climb isn't on this device. Self-clearing on consume; survives the
    /// cold-start window where the root hasn't been built yet.
    var pendingKilterClimb: KilterClimbLink?

    /// One-shot routine-import intent (workout-redesign E6, the `pendingKilterClimb` pattern): the shell's
    /// `onOpenURL` sets this from a scanned/opened `snappet://routine/v1/<blob>` before `open(module:
    /// "workout-log")`, and `WorkoutHomeView` consumes it on appear/change — the shell can't insert the
    /// routine itself because import is user-confirmed (an import-confirm preview with the "these N aren't
    /// in your library" landing) and inserts a NEW local `Routine` (new UUID, never overwrite) into the
    /// tracker's model context. Self-clearing on consume; survives the cold-start window before the root
    /// is built (`initial: true` on the consumer, the Kilter precedent).
    var pendingRoutineImport: SharedRoutine?

    /// One-shot festival-import intent (festival prompt 05, the `pendingRoutineImport` pattern): the
    /// shell's `onOpenURL` — or an in-app scan from the festival share sheet — sets this from a
    /// `snappet://festival/…` code before `open(module: "festival")`, and `FestivalRootView` consumes it
    /// into an import-confirm preview (install a new lineup / apply a shared plan; a hosted install-link
    /// is fetched first). Never silent, never overwriting. Self-clearing on consume; survives the
    /// cold-start window before the root is built (`initial: true` on the consumer, the Kilter precedent).
    var pendingFestivalImport: SharedLineup?

    /// One-shot household-join intent (household prompt 02, the `pendingFestivalImport` pattern): a scanned
    /// or opened `snappet://household/join?…` invite. `HouseholdRootView` consumes it into the join-confirm
    /// sheet. Self-clearing on consume.
    var pendingHouseholdJoin: HouseholdInvite?

    /// One-shot "start a focus timer" intent (#81 Phase 2): the Today widget's Start-focus button
    /// (`snappet://pomodoro/start`) and the shell's `onOpenURL` set this before `open(module:
    /// "pomodoro")`, and `PomodoroRootView` consumes it on appear/change to call `timer.start()` —
    /// the engine is app-owned (`AppModel.pomodoro`), so the start has to happen inside the module.
    /// Self-clearing on consume; survives the cold-start window before the view is built.
    var pendingPomodoroStart = false

    /// One-shot Quick-Journal intent (#81 Phase 3): the Siri `QuickJournalIntent` (via the App-Group
    /// action inbox + `RootShell` dispatch) sets this before `open(module: "journal")`, and
    /// `JournalRootView` consumes it to open a new entry — prefilled with `text` when dictated.
    /// `nil` = nothing pending; a non-nil request with `text == nil` = a blank new entry.
    var pendingJournalCompose: JournalComposeRequest?

    init(initialTab: SuiteTab = .home) {
        tab = initialTab
    }

    func push<V: Hashable>(_ value: V) {
        let entering = path.isEmpty ? (value as? ModuleRoute)?.id : nil
        path.append(value)
        if let entering { rootModule = entering }
    }

    /// Back to the open mini-app's first screen, keeping that screen (prompt 335). Nothing to do at the App
    /// Library or on a mini-app's first screen. `rootModule` does not change: the base of the stack stays.
    func popToModuleRoot() {
        guard path.count > 1 else { return }
        path.removeLast(path.count - 1)
    }

    /// Show mini-app `id`'s first screen from anywhere (prompt 335). Already inside it: pop the screens above it and
    /// keep the first screen as it is (its state, its open player). Anywhere else: `open(module:)`.
    ///
    /// The old `popToRoot()` emptied the whole Apps stack, so its one caller (a routine code scanned from a routine's
    /// share sheet) landed on the App Library with the screen that shows the import preview gone.
    func showRoot(ofModule id: String) {
        guard rootModule == id, !path.isEmpty else { open(module: id); return }
        tab = .apps
        popToModuleRoot()
    }

    /// Deep-link entry, usable from anywhere in the shell: jump to the Apps tab and **replace**
    /// the stack with the module's root (replacing — not appending — so repeated entries can't
    /// pile a stale stack). For a screen deeper inside the module, `push` its typed route right
    /// after (e.g. `open(module: "kilter"); push(KilterPlanRoute())`).
    func open(module id: String) {
        tab = .apps
        path = NavigationPath([ModuleRoute(id: id)])
        rootModule = id
        workoutPlayerOpen = false
    }
}

/// Route value for entering a mini-app (push by module id) — from the App Library's cards, a Home
/// feed row / Today card, or a future external deep link.
///
/// `zoomSourceID` names the `matchedTransitionSource` of the **card actually tapped** (the grid
/// card's module id, or the flagship hero's own id), so the zoom animates from the right card —
/// the hero used to borrow the grid card's source and zoomed from the wrong tile (#71 review fix).
/// `nil` (the default — programmatic entries like `open(module:)` and the Pomodoro re-entry chip)
/// means a plain push: an entry that wasn't a registered card must not claim one's source.
struct ModuleRoute: Hashable {
    let id: String
    var zoomSourceID: String? = nil
}

/// A pending Quick-Journal compose request carried by `SuiteRouter.pendingJournalCompose` (#81
/// Phase 3). `text` is the dictated/typed note when the Siri intent supplied one (nil = blank entry).
struct JournalComposeRequest: Equatable {
    var text: String?
}
