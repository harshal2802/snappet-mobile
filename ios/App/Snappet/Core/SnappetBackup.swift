import Foundation
import SwiftData

/// Why a backup file can't be read/restored. User-facing copy via `errorDescription`.
enum SnappetBackupError: LocalizedError, Equatable {
    case notABackup
    case unsupportedVersion(Int)
    case damaged

    var errorDescription: String? {
        switch self {
        case .notABackup:
            return "This file isn't a Snappet backup."
        case .unsupportedVersion(let v):
            return "This backup uses format \(v); this version of Snappet reads format "
                + "\(SnappetBackup.formatVersion). Re-export it from the app that made it."
        case .damaged:
            return "This backup file is damaged or incomplete."
        }
    }
}

/// The Snappet suite backup codec (issue #68): ONE versioned JSON document holding every row
/// of every `SnappetSchema` model, so the whole on-device store can be written to Files and
/// restored later (replace-everything, the Android #84 shared semantics).
///
/// iOS design note — explicit rows, not SQLite-level dumps: the Android backup reads tables
/// schema-agnostically, but SwiftData doesn't expose its storage, so each `@Model` gets a
/// `Codable & Hashable` **Row** mirror of its *stored* properties (raw enum strings stay raw —
/// no value is laundered through an enum and lost). The drift hazard that creates is fenced by
/// `coveredModels`: a unit test fails the build's test run whenever `SnappetSchema.models`
/// gains a model the codec doesn't cover.
///
/// Purity split: `encode`/`decode` are pure data↔data (unit-tested without a store);
/// `snapshot(of:)`/`restore(_:into:)` are the thin SwiftData edge (unit-tested against an
/// in-memory container).
///
/// Format choices (also see decisions.md 2026-06-10):
/// - `Date`s use the encoder default (`deferredToDate`, seconds since the reference date as a
///   `Double`) — the only representation that round-trips a `Date` **exactly**; ISO-8601 would
///   truncate sub-second precision and break restore fidelity.
/// - Compact JSON (`sortedKeys`, no pretty-print): workout/Kilter HR series are kept at FULL
///   fidelity (a backup must restore what was there — downsampling would corrupt the source of
///   truth), so compactness is the lever that keeps an HR-heavy backup small enough to drop
///   into an iCloud Drive folder (~100 bytes/sample ⇒ a few hundred KB per hour-long session).
enum SnappetBackup {
    static let kind = "snappet.backup"
    static let formatVersion = 1

    /// Every model this codec covers. MUST stay in lockstep with `SnappetSchema.models` —
    /// `SnappetBackupTests.testCodecCoversEverySchemaModel` is the tripwire.
    static let coveredModels: [any PersistentModel.Type] = [
        UsageRecord.self,
        PomodoroSession.self,
        Habit.self, HabitCompletion.self,
        JournalEntry.self,
        ExpenseGroup.self, ExpenseRecord.self,
        BudgetCategory.self, BudgetTransaction.self,
        Routine.self, WorkoutSession.self, CustomExercise.self, SessionMedia.self,
        TimedExerciseCatalog.self,
        StudioProject.self,
        TipCalculation.self,
        KilterLogEntry.self, KilterSession.self, KilterFavorite.self, KilterCreatedClimb.self,
        KilterPlan.self, KilterLitEvent.self,
        FeedActivity.self, FeedReaction.self, FeedSaveItem.self, FeedShareEvent.self, FeedOutboxEntry.self,
        WardrobeItem.self, WardrobePhoto.self, WardrobeVocabulary.self, WardrobeTidyEdit.self,
        WearEvent.self, WardrobeOutfit.self,
        FestivalLineup.self, FestivalStar.self, FestivalAttendance.self, FestivalClipTag.self, FestivalNightStretch.self,
        Household.self, HouseholdOpRecord.self, HouseholdPeer.self,
        ClipOverlayDefaults.self,
        LibraryEntry.self,
    ]

    // MARK: - The envelope

    /// The whole store as one Codable value. One array per `@Model`; arrays are sorted by a
    /// stable per-row key so the same store always encodes to the same bytes (diffable, and
    /// re-export-equality is testable). `Sendable` (explicitly, with the rows) because
    /// `BackupView` decodes a picked file OFF the main actor and hands the result back.
    struct File: Codable, Hashable, Sendable {
        var kind: String = SnappetBackup.kind
        var formatVersion: Int = SnappetBackup.formatVersion
        var exportedAt: Date = .now

        var usageRecords: [UsageRecordRow] = []
        var pomodoroSessions: [PomodoroSessionRow] = []
        var habits: [HabitRow] = []
        var habitCompletions: [HabitCompletionRow] = []
        var journalEntries: [JournalEntryRow] = []
        var expenseGroups: [ExpenseGroupRow] = []
        var expenseRecords: [ExpenseRecordRow] = []
        var budgetCategories: [BudgetCategoryRow] = []
        var budgetTransactions: [BudgetTransactionRow] = []
        var routines: [RoutineRow] = []
        var workoutSessions: [WorkoutSessionRow] = []
        var customExercises: [CustomExerciseRow] = []
        var sessionMedia: [SessionMediaRow] = []
        var timedExerciseCatalog: [TimedExerciseCatalogRow] = []
        var studioProjects: [StudioProjectRow] = []
        var tipCalculations: [TipCalculationRow] = []
        var kilterLogEntries: [KilterLogEntryRow] = []
        var kilterSessions: [KilterSessionRow] = []
        var kilterFavorites: [KilterFavoriteRow] = []
        var kilterCreatedClimbs: [KilterCreatedClimbRow] = []
        var kilterPlans: [KilterPlanRow] = []
        var kilterLitEvents: [KilterLitEventRow] = []
        var feedActivities: [FeedActivityRow] = []
        var feedReactions: [FeedReactionRow] = []
        var feedSaveItems: [FeedSaveItemRow] = []
        var feedShareEvents: [FeedShareEventRow] = []
        var feedOutbox: [FeedOutboxEntryRow] = []
        // Wardrobe — defaulted so pre-wardrobe backup blobs (no such keys) still decode.
        var wardrobeItems: [WardrobeItemRow] = []
        /// Extra garment photos (wardrobe prompt 04). Defaulted so pre-04 blobs still decode.
        var wardrobePhotos: [WardrobePhotoRow] = []
        /// Remembered custom dropdown values + the tidy-up undo log (wardrobe prompt 05).
        var wardrobeVocabulary: [WardrobeVocabularyRow] = []
        var wardrobeTidyEdits: [WardrobeTidyEditRow] = []
        var wearEvents: [WearEventRow] = []
        var wardrobeOutfits: [WardrobeOutfitRow] = []
        // Festival — defaulted so pre-festival backup blobs still decode.
        var festivalLineups: [FestivalLineupRow] = []
        var festivalStars: [FestivalStarRow] = []
        var festivalAttendance: [FestivalAttendanceRow] = []
        // Festival clip tags — defaulted so prompt-02-era backup blobs still decode.
        var festivalClipTags: [FestivalClipTagRow] = []
        // Festival night stretches (prompt 232) — defaulted so older blobs still decode.
        var festivalNightStretches: [FestivalNightStretchRow] = []
        // Household — defaulted so pre-household backup blobs still decode.
        var households: [HouseholdRow] = []
        var householdOps: [HouseholdOpRecordRow] = []
        var householdPeers: [HouseholdPeerRow] = []
        // Clips overlay style (prompt 163) — defaulted so older backup blobs still decode.
        var clipOverlayDefaults: [ClipOverlayDefaultsRow] = []
        // Library pins / hides (prompt 185) — defaulted so older backup blobs still decode.
        var libraryEntries: [LibraryEntryRow] = []

        /// Total rows across every model — for "Backed up N records" / restore confirmation copy.
        ///
        /// Summed imperatively into an explicitly-typed `Int` accumulator — deliberately NOT a 20-term
        /// `+` chain, and NOT a 20-element array literal + `reduce(0, +)`. Both of those forms overflow
        /// Swift's expression type-checker budget ("unable to type-check this expression in reasonable
        /// time") on a *clean* build, on different toolchains (the `+` chain on Xcode 26.3, the array
        /// literal on 26.5 — neither shape survives both). A plain running total is trivial for the
        /// type-checker everywhere. Keep it imperative — do not "simplify" it back into one expression.
        var recordCount: Int {
            var n = 0
            n += usageRecords.count
            n += pomodoroSessions.count
            n += habits.count
            n += habitCompletions.count
            n += journalEntries.count
            n += expenseGroups.count
            n += expenseRecords.count
            n += budgetCategories.count
            n += budgetTransactions.count
            n += routines.count
            n += workoutSessions.count
            n += customExercises.count
            n += sessionMedia.count
            n += timedExerciseCatalog.count
            n += studioProjects.count
            n += tipCalculations.count
            n += kilterLogEntries.count
            n += kilterSessions.count
            n += kilterFavorites.count
            n += kilterCreatedClimbs.count
            n += kilterPlans.count
            n += kilterLitEvents.count
            n += feedActivities.count
            n += feedReactions.count
            n += feedSaveItems.count
            n += feedShareEvents.count
            n += feedOutbox.count
            n += wardrobeItems.count
            n += wardrobePhotos.count
            n += wardrobeVocabulary.count
            n += wardrobeTidyEdits.count
            n += wearEvents.count
            n += wardrobeOutfits.count
            n += festivalLineups.count
            n += festivalStars.count
            n += festivalAttendance.count
            n += festivalClipTags.count
            n += festivalNightStretches.count
            n += households.count
            n += householdOps.count
            n += householdPeers.count
            n += clipOverlayDefaults.count
            n += libraryEntries.count
            return n
        }
    }

    // MARK: - Pure codec (data ↔ data)

    static func encode(_ file: File) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(file)
    }

    /// Strict same-version decode (#84 shared decision): a wrong-version file is rejected with
    /// a clear error — never best-effort-restored. ONE full-document parse in the happy path:
    /// the old sentinel-probe-then-decode paid the whole JSON parse TWICE (`JSONDecoder` parses
    /// the entire document even for a two-key probe), which a multi-MB HR-heavy backup turned
    /// into a visible stall (#68 review fix 7). The cheap probe now runs only to *classify a
    /// failure* — garbage/foreign JSON still gets the friendly `.notABackup`, a wrong version
    /// `.unsupportedVersion`, and a shape-broken same-version file `.damaged`.
    static func decode(_ data: Data) throws -> File {
        if let file = try? JSONDecoder().decode(File.self, from: data) {
            guard file.kind == kind else { throw SnappetBackupError.notABackup }
            guard file.formatVersion == formatVersion else {
                throw SnappetBackupError.unsupportedVersion(file.formatVersion)
            }
            return file
        }
        struct Probe: Decodable {
            var kind: String?
            var formatVersion: Int?
        }
        guard let probe = try? JSONDecoder().decode(Probe.self, from: data),
              probe.kind == kind, let version = probe.formatVersion else {
            throw SnappetBackupError.notABackup
        }
        guard version == formatVersion else { throw SnappetBackupError.unsupportedVersion(version) }
        throw SnappetBackupError.damaged
    }

    // MARK: - The SwiftData edge

    /// Read every model into one `File`. Rows are sorted in memory (not via `SortDescriptor`)
    /// so the ordering rule lives with the codec and the fetch stays trivial.
    static func snapshot(of context: ModelContext) throws -> File {
        func all<M: PersistentModel>(_ type: M.Type) throws -> [M] {
            try context.fetch(FetchDescriptor<M>())
        }
        var file = File()
        file.usageRecords = try all(UsageRecord.self).map(UsageRecordRow.init).sorted(by: rowKey)
        file.pomodoroSessions = try all(PomodoroSession.self).map(PomodoroSessionRow.init).sorted(by: rowKey)
        file.habits = try all(Habit.self).map(HabitRow.init).sorted(by: rowKey)
        file.habitCompletions = try all(HabitCompletion.self).map(HabitCompletionRow.init).sorted(by: rowKey)
        file.journalEntries = try all(JournalEntry.self).map(JournalEntryRow.init).sorted(by: rowKey)
        file.expenseGroups = try all(ExpenseGroup.self).map(ExpenseGroupRow.init).sorted(by: rowKey)
        file.expenseRecords = try all(ExpenseRecord.self).map(ExpenseRecordRow.init).sorted(by: rowKey)
        file.budgetCategories = try all(BudgetCategory.self).map(BudgetCategoryRow.init).sorted(by: rowKey)
        file.budgetTransactions = try all(BudgetTransaction.self).map(BudgetTransactionRow.init).sorted(by: rowKey)
        file.routines = try all(Routine.self).map(RoutineRow.init).sorted(by: rowKey)
        file.workoutSessions = try all(WorkoutSession.self).map(WorkoutSessionRow.init).sorted(by: rowKey)
        file.customExercises = try all(CustomExercise.self).map(CustomExerciseRow.init).sorted(by: rowKey)
        file.sessionMedia = try all(SessionMedia.self).map(SessionMediaRow.init).sorted(by: rowKey)
        file.timedExerciseCatalog = try all(TimedExerciseCatalog.self).map(TimedExerciseCatalogRow.init).sorted(by: rowKey)
        file.studioProjects = try all(StudioProject.self).map(StudioProjectRow.init).sorted(by: rowKey)
        file.tipCalculations = try all(TipCalculation.self).map(TipCalculationRow.init).sorted(by: rowKey)
        file.kilterLogEntries = try all(KilterLogEntry.self).map(KilterLogEntryRow.init).sorted(by: rowKey)
        file.kilterSessions = try all(KilterSession.self).map(KilterSessionRow.init).sorted(by: rowKey)
        file.kilterFavorites = try all(KilterFavorite.self).map(KilterFavoriteRow.init).sorted(by: rowKey)
        file.kilterCreatedClimbs = try all(KilterCreatedClimb.self).map(KilterCreatedClimbRow.init).sorted(by: rowKey)
        file.kilterPlans = try all(KilterPlan.self).map(KilterPlanRow.init).sorted(by: rowKey)
        file.kilterLitEvents = try all(KilterLitEvent.self).map(KilterLitEventRow.init).sorted(by: rowKey)
        file.feedActivities = try all(FeedActivity.self).map(FeedActivityRow.init).sorted(by: rowKey)
        file.feedReactions = try all(FeedReaction.self).map(FeedReactionRow.init).sorted(by: rowKey)
        file.feedSaveItems = try all(FeedSaveItem.self).map(FeedSaveItemRow.init).sorted(by: rowKey)
        file.feedShareEvents = try all(FeedShareEvent.self).map(FeedShareEventRow.init).sorted(by: rowKey)
        file.feedOutbox = try all(FeedOutboxEntry.self).map(FeedOutboxEntryRow.init).sorted(by: rowKey)
        file.wardrobeItems = try all(WardrobeItem.self).map(WardrobeItemRow.init).sorted(by: rowKey)
        file.wardrobePhotos = try all(WardrobePhoto.self).map(WardrobePhotoRow.init).sorted(by: rowKey)
        file.wardrobeVocabulary = try all(WardrobeVocabulary.self).map(WardrobeVocabularyRow.init).sorted(by: rowKey)
        file.wardrobeTidyEdits = try all(WardrobeTidyEdit.self).map(WardrobeTidyEditRow.init).sorted(by: rowKey)
        file.wearEvents = try all(WearEvent.self).map(WearEventRow.init).sorted(by: rowKey)
        file.wardrobeOutfits = try all(WardrobeOutfit.self).map(WardrobeOutfitRow.init).sorted(by: rowKey)
        file.festivalLineups = try all(FestivalLineup.self).map(FestivalLineupRow.init).sorted(by: rowKey)
        file.festivalStars = try all(FestivalStar.self).map(FestivalStarRow.init).sorted(by: rowKey)
        file.festivalAttendance = try all(FestivalAttendance.self).map(FestivalAttendanceRow.init).sorted(by: rowKey)
        file.festivalClipTags = try all(FestivalClipTag.self).map(FestivalClipTagRow.init).sorted(by: rowKey)
        file.festivalNightStretches = try all(FestivalNightStretch.self).map(FestivalNightStretchRow.init).sorted(by: rowKey)
        file.households = try all(Household.self).map(HouseholdRow.init).sorted(by: rowKey)
        file.householdOps = try all(HouseholdOpRecord.self).map(HouseholdOpRecordRow.init).sorted(by: rowKey)
        file.householdPeers = try all(HouseholdPeer.self).map(HouseholdPeerRow.init).sorted(by: rowKey)
        file.clipOverlayDefaults = try all(ClipOverlayDefaults.self).map(ClipOverlayDefaultsRow.init).sorted(by: rowKey)
        file.libraryEntries = try all(LibraryEntry.self).map(LibraryEntryRow.init).sorted(by: rowKey)
        return file
    }

    private static func rowKey<R: BackupRow>(_ a: R, _ b: R) -> Bool { a.sortKey < b.sortKey }

    /// Replace **everything** in the store with the file's contents. The caller has already
    /// decoded (= fully validated) the file, so the only remaining failure is the store itself.
    /// Delete-all + insert-all + ONE `save()` keeps the swap a single transaction — unique-key
    /// overlap between old and new rows (e.g. the same `KilterFavorite.climbUUID`) resolves
    /// inside that save; a throw rolls the context back with the old data intact.
    ///
    /// ⚠️ Live `@Model` references: callers holding a row of any covered model (the
    /// AppModel-owned `KilterSessionManager.current`) must detach them BEFORE calling this —
    /// every existing row is deleted, and a later write through a stale reference traps.
    /// `BackupView.runRestore()` does (`detachForStoreRestore()`).
    static func restore(_ file: File, into context: ModelContext) throws {
        func deleteAll<M: PersistentModel>(_ type: M.Type) throws {
            for row in try context.fetch(FetchDescriptor<M>()) { context.delete(row) }
        }
        /// First-wins dedupe by a row's identity key. Duplicate ids are *legal JSON* a
        /// tampered/hand-duplicated backup can carry — they must never enter the store, where
        /// they'd corrupt FK joins and id-keyed lookups (`ModuleExports`' CSV dictionaries
        /// assume id uniqueness). Rows with no natural identity (UsageRecord, JournalEntry,
        /// HabitCompletion, …) insert as-is: duplicates there are valid data. Chosen over
        /// reject-at-decode — see decisions.md 2026-06-10 (#68 review fix 4).
        func uniqued<R, ID: Hashable>(_ rows: [R], by id: (R) -> ID) -> [R] {
            var seen = Set<ID>()
            return rows.filter { seen.insert(id($0)).inserted }
        }
        do {
            // Deletes are HAND-LISTED per model, beside their inserts — deliberately NOT a
            // loop over `coveredModels`. A future model wired into the schema + the tripwire
            // list but not into File/snapshot/restore then fails SAFE: its rows survive a
            // restore (and the recordCount tests catch the drift) instead of being silently
            // wiped with nothing re-inserted (#68 review fix 5).
            try deleteAll(UsageRecord.self)
            file.usageRecords.forEach { context.insert($0.make()) }
            try deleteAll(PomodoroSession.self)
            file.pomodoroSessions.forEach { context.insert($0.make()) }
            try deleteAll(Habit.self)
            uniqued(file.habits, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(HabitCompletion.self)
            file.habitCompletions.forEach { context.insert($0.make()) }
            try deleteAll(JournalEntry.self)
            file.journalEntries.forEach { context.insert($0.make()) }
            try deleteAll(ExpenseGroup.self)
            uniqued(file.expenseGroups, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(ExpenseRecord.self)
            file.expenseRecords.forEach { context.insert($0.make()) }
            try deleteAll(BudgetCategory.self)
            uniqued(file.budgetCategories, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(BudgetTransaction.self)
            file.budgetTransactions.forEach { context.insert($0.make()) }
            try deleteAll(Routine.self)
            uniqued(file.routines, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(WorkoutSession.self)
            uniqued(file.workoutSessions, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(CustomExercise.self)
            uniqued(file.customExercises, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(SessionMedia.self)
            uniqued(file.sessionMedia, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(TimedExerciseCatalog.self)
            uniqued(file.timedExerciseCatalog, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(StudioProject.self)
            uniqued(file.studioProjects, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(TipCalculation.self)
            file.tipCalculations.forEach { context.insert($0.make()) }
            try deleteAll(KilterLogEntry.self)
            file.kilterLogEntries.forEach { context.insert($0.make()) }
            try deleteAll(KilterSession.self)
            uniqued(file.kilterSessions, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(KilterFavorite.self)
            uniqued(file.kilterFavorites, by: \.climbUUID).forEach { context.insert($0.make()) }
            try deleteAll(KilterCreatedClimb.self)
            uniqued(file.kilterCreatedClimbs, by: \.uuid).forEach { context.insert($0.make()) }
            try deleteAll(KilterPlan.self)
            uniqued(file.kilterPlans, by: \.id).forEach { context.insert($0.make()) }
            // No @Attribute(.unique): a climb can be lit in many sessions, and dedup is enforced at
            // CAPTURE time (per climb-per-session), not by a store-level key — so rows insert as-is
            // (like KilterLogEntry). A hand-duplicated backup row is valid data, not a join hazard.
            try deleteAll(KilterLitEvent.self)
            file.kilterLitEvents.forEach { context.insert($0.make()) }
            try deleteAll(FeedActivity.self)
            uniqued(file.feedActivities, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(FeedReaction.self)
            uniqued(file.feedReactions, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(FeedSaveItem.self)
            uniqued(file.feedSaveItems, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(FeedShareEvent.self)
            uniqued(file.feedShareEvents, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(FeedOutboxEntry.self)
            uniqued(file.feedOutbox, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(WardrobeItem.self)
            try deleteAll(WardrobePhoto.self)
            try deleteAll(WardrobeVocabulary.self)
            try deleteAll(WardrobeTidyEdit.self)
            uniqued(file.wardrobeItems, by: \.id).forEach { context.insert($0.make()) }
            uniqued(file.wardrobePhotos, by: \.id).forEach { context.insert($0.make()) }
            uniqued(file.wardrobeVocabulary, by: \.id).forEach { context.insert($0.make()) }
            uniqued(file.wardrobeTidyEdits, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(WearEvent.self)
            uniqued(file.wearEvents, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(WardrobeOutfit.self)
            uniqued(file.wardrobeOutfits, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(FestivalLineup.self)
            uniqued(file.festivalLineups, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(FestivalStar.self)
            uniqued(file.festivalStars, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(FestivalAttendance.self)
            uniqued(file.festivalAttendance, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(FestivalClipTag.self)
            uniqued(file.festivalClipTags, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(FestivalNightStretch.self)
            uniqued(file.festivalNightStretches, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(Household.self)
            uniqued(file.households, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(HouseholdOpRecord.self)
            uniqued(file.householdOps, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(HouseholdPeer.self)
            uniqued(file.householdPeers, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(ClipOverlayDefaults.self)
            uniqued(file.clipOverlayDefaults, by: \.id).forEach { context.insert($0.make()) }
            try deleteAll(LibraryEntry.self)
            uniqued(file.libraryEntries, by: \.id).forEach { context.insert($0.make()) }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

/// A snapshot row: Codable both ways + a stable in-file ordering key. `Sendable` so a
/// decoded `File` can cross from the off-main decode task back to the UI (every row is a
/// pure value mirror — stored properties only).
protocol BackupRow: Codable, Hashable, Sendable {
    var sortKey: String { get }
}

// MARK: - Rows (one per @Model — stored properties only, raw strings kept raw)

extension SnappetBackup {
    struct UsageRecordRow: BackupRow {
        var module: String
        var action: String
        var summary: String
        var metric: Double?
        var timestamp: Date

        init(_ m: UsageRecord) {
            module = m.module; action = m.action; summary = m.summary
            metric = m.metric; timestamp = m.timestamp
        }
        func make() -> UsageRecord {
            UsageRecord(module: module, action: action, summary: summary,
                        metric: metric, timestamp: timestamp)
        }
        var sortKey: String { "\(timestamp.timeIntervalSinceReferenceDate)|\(module)|\(action)|\(summary)" }
    }

    struct PomodoroSessionRow: BackupRow {
        var minutes: Int
        var completedAt: Date

        init(_ m: PomodoroSession) { minutes = m.minutes; completedAt = m.completedAt }
        func make() -> PomodoroSession { PomodoroSession(minutes: minutes, completedAt: completedAt) }
        var sortKey: String { "\(completedAt.timeIntervalSinceReferenceDate)|\(minutes)" }
    }

    struct HabitRow: BackupRow {
        var id: UUID
        var name: String
        var symbol: String
        var createdAt: Date

        /// Optional → backups written before prompt 137 decode as an every-day habit.
        var weekdays: [Int]?
        var skippedDayKeys: [Int]?
        var skipsBreakStreak: Bool?
        init(_ m: Habit) {
            id = m.id; name = m.name; symbol = m.symbol; createdAt = m.createdAt
            weekdays = m.weekdays; skippedDayKeys = m.skippedDayKeys; skipsBreakStreak = m.skipsBreakStreak
        }
        func make() -> Habit {
            let h = Habit(id: id, name: name, symbol: symbol, createdAt: createdAt)
            h.weekdays = weekdays; h.skippedDayKeys = skippedDayKeys; h.skipsBreakStreak = skipsBreakStreak
            return h
        }
        var sortKey: String { id.uuidString }
    }

    struct HabitCompletionRow: BackupRow {
        var habitID: UUID
        var day: Date

        init(_ m: HabitCompletion) { habitID = m.habitID; day = m.day }
        func make() -> HabitCompletion { HabitCompletion(habitID: habitID, day: day) }
        var sortKey: String { "\(habitID.uuidString)|\(day.timeIntervalSinceReferenceDate)" }
    }

    struct JournalEntryRow: BackupRow {
        var title: String
        var body: String
        var createdAt: Date
        var updatedAt: Date
        var tags: [String]

        init(_ m: JournalEntry) {
            title = m.title; body = m.body; createdAt = m.createdAt
            updatedAt = m.updatedAt; tags = m.tags
        }
        func make() -> JournalEntry {
            let entry = JournalEntry(title: title, body: body, createdAt: createdAt, updatedAt: updatedAt)
            entry.tags = tags   // verbatim — the init re-normalizes, a restore must not
            return entry
        }
        var sortKey: String { "\(createdAt.timeIntervalSinceReferenceDate)|\(title)" }
    }

    struct ExpenseGroupRow: BackupRow {
        var id: UUID
        var name: String
        var participants: [String]
        var createdAt: Date

        init(_ m: ExpenseGroup) {
            id = m.id; name = m.name; participants = m.participants; createdAt = m.createdAt
        }
        func make() -> ExpenseGroup {
            ExpenseGroup(id: id, name: name, participants: participants, createdAt: createdAt)
        }
        var sortKey: String { id.uuidString }
    }

    struct ExpenseRecordRow: BackupRow {
        var groupID: UUID
        var title: String
        var amount: Double
        var payer: String
        var participants: [String]
        var date: Date
        var isSettlement: Bool
        var items: [ReceiptItem]
        var taxAmount: Double
        var discountAmount: Double

        init(_ m: ExpenseRecord) {
            groupID = m.groupID; title = m.title; amount = m.amount; payer = m.payer
            participants = m.participants; date = m.date; isSettlement = m.isSettlement
            items = m.items; taxAmount = m.taxAmount; discountAmount = m.discountAmount
        }
        func make() -> ExpenseRecord {
            ExpenseRecord(groupID: groupID, title: title, amount: amount, payer: payer,
                          participants: participants, date: date, isSettlement: isSettlement,
                          items: items, taxAmount: taxAmount, discountAmount: discountAmount)
        }
        var sortKey: String { "\(groupID.uuidString)|\(date.timeIntervalSinceReferenceDate)|\(title)" }
    }

    struct BudgetCategoryRow: BackupRow {
        var id: UUID
        var name: String
        var monthlyLimit: Double
        var createdAt: Date

        init(_ m: BudgetCategory) {
            id = m.id; name = m.name; monthlyLimit = m.monthlyLimit; createdAt = m.createdAt
        }
        func make() -> BudgetCategory {
            BudgetCategory(id: id, name: name, monthlyLimit: monthlyLimit, createdAt: createdAt)
        }
        var sortKey: String { id.uuidString }
    }

    struct BudgetTransactionRow: BackupRow {
        var categoryID: UUID
        var amount: Double
        var note: String
        var date: Date

        init(_ m: BudgetTransaction) {
            categoryID = m.categoryID; amount = m.amount; note = m.note; date = m.date
        }
        func make() -> BudgetTransaction {
            BudgetTransaction(categoryID: categoryID, amount: amount, note: note, date: date)
        }
        var sortKey: String { "\(categoryID.uuidString)|\(date.timeIntervalSinceReferenceDate)|\(note)" }
    }

    struct RoutineRow: BackupRow {
        var id: UUID
        var name: String
        var exercises: [RoutineExercise]
        var createdAt: Date
        var updatedAt: Date
        var isStarter: Bool
        var starterKey: String?
        var sportRaw: String?
        var levelRaw: String?
        var tags: [String]
        var detail: String?
        var sourceLabel: String?
        var sourceURL: String?
        /// Optional → backups written before prompt 136 decode with no schedule.
        var scheduleData: Data?
        var linkedHabitID: UUID?

        init(_ m: Routine) {
            id = m.id; name = m.name; exercises = m.exercises
            createdAt = m.createdAt; updatedAt = m.updatedAt
            isStarter = m.isStarter; starterKey = m.starterKey
            sportRaw = m.sportRaw; levelRaw = m.levelRaw
            tags = m.tags; detail = m.detail
            sourceLabel = m.sourceLabel; sourceURL = m.sourceURL
            scheduleData = m.scheduleData
            linkedHabitID = m.linkedHabitID
        }
        func make() -> Routine {
            let r = Routine(id: id, name: name, exercises: exercises,
                            createdAt: createdAt, updatedAt: updatedAt,
                            isStarter: isStarter, starterKey: starterKey,
                            tags: tags, detail: detail,
                            sourceLabel: sourceLabel, sourceURL: sourceURL)
            // Raw, not via the enum init: an unrecognized stored value must survive verbatim.
            r.sportRaw = sportRaw
            r.levelRaw = levelRaw
            r.scheduleData = scheduleData
            r.linkedHabitID = linkedHabitID
            return r
        }
        var sortKey: String { id.uuidString }
    }

    struct WorkoutSessionRow: BackupRow {
        var id: UUID
        var routineID: UUID?
        var routineName: String
        var startedAt: Date
        var completedAt: Date?
        var exercises: [SessionExercise]
        var hrSeries: [HRPoint]
        var maxHR: Double?
        var restHR: Double?
        var metricsSourceRaw: String?
        var kcalEstimate: Double?
        // Apple Watch anchor marker (watch-workouts-clips P1) — defaulted to nil so a pre-change backup
        // blob (no such key) still decodes (synthesized Decodable skips an absent optional with a
        // default), mirroring the SwiftData lightweight migration on the @Model side. Preserves whether a
        // restored session is a watch import (else it would resurface as a tracked gym session).
        var healthKitWorkoutUUID: UUID? = nil
        var hkEnergyKcal: Double? = nil
        var hkDistanceMeters: Double? = nil
        /// WHO wrote an imported workout (prompt 129). Optional so backup files written before
        /// this column shipped still decode (missing key → nil → the model's default) — the
        /// prompt-07 rule: a new column on a backed-up model gets an Optional row mirror AND a
        /// restored-model assertion, because snapshot equality is blind to a field no row carries.
        var importSourceName: String? = nil
        var importSourceProductType: String? = nil
        /// The end-of-session note (prompt 345). Optional with a default, so older backup files decode.
        var feedbackText: String? = nil

        init(_ m: WorkoutSession) {
            id = m.id; routineID = m.routineID; routineName = m.routineName
            startedAt = m.startedAt; completedAt = m.completedAt
            exercises = m.exercises; hrSeries = m.hrSeries
            maxHR = m.maxHR; restHR = m.restHR
            metricsSourceRaw = m.metricsSourceRaw; kcalEstimate = m.kcalEstimate
            healthKitWorkoutUUID = m.healthKitWorkoutUUID
            hkEnergyKcal = m.hkEnergyKcal; hkDistanceMeters = m.hkDistanceMeters
            importSourceName = m.importSourceName
            importSourceProductType = m.importSourceProductType
            feedbackText = m.feedbackText
        }
        func make() -> WorkoutSession {
            let s = WorkoutSession(id: id, routineID: routineID, routineName: routineName,
                                   startedAt: startedAt, completedAt: completedAt, exercises: exercises,
                                   hrSeries: hrSeries, maxHR: maxHR, restHR: restHR,
                                   metricsSourceRaw: metricsSourceRaw, kcalEstimate: kcalEstimate,
                                   healthKitWorkoutUUID: healthKitWorkoutUUID,
                                   hkEnergyKcal: hkEnergyKcal, hkDistanceMeters: hkDistanceMeters)
            s.importSourceName = importSourceName ?? ""
            s.importSourceProductType = importSourceProductType ?? ""
            s.feedbackText = feedbackText
            return s
        }
        var sortKey: String { id.uuidString }
    }

    struct CustomExerciseRow: BackupRow {
        var id: String
        var name: String
        var categoryRaw: String
        var levelRaw: String
        var forceRaw: String?
        var mechanicRaw: String?
        var equipmentRaw: String?
        var primaryMuscles: [String]
        var secondaryMuscles: [String]
        var instructions: [String]
        var createdAt: Date

        init(_ m: CustomExercise) {
            id = m.id; name = m.name; categoryRaw = m.categoryRaw; levelRaw = m.levelRaw
            forceRaw = m.forceRaw; mechanicRaw = m.mechanicRaw; equipmentRaw = m.equipmentRaw
            primaryMuscles = m.primaryMuscles; secondaryMuscles = m.secondaryMuscles
            instructions = m.instructions; createdAt = m.createdAt
        }
        func make() -> CustomExercise {
            let c = CustomExercise(id: id, name: name, instructions: instructions, createdAt: createdAt)
            // The init takes typed enums; write the stored raws directly so nothing is laundered.
            c.categoryRaw = categoryRaw
            c.levelRaw = levelRaw
            c.forceRaw = forceRaw
            c.mechanicRaw = mechanicRaw
            c.equipmentRaw = equipmentRaw
            c.primaryMuscles = primaryMuscles
            c.secondaryMuscles = secondaryMuscles
            return c
        }
        var sortKey: String { id }
    }

    struct SessionMediaRow: BackupRow {
        var id: UUID
        var sessionID: UUID
        var localIdentifier: String
        var kindRaw: String
        var offsetSec: Double
        var durationSec: Double?
        var addedManually: Bool
        var assignedExerciseID: UUID?
        var assignedSetIndex: Int?
        var assignmentSourceRaw: String
        var assignedClimbUUID: String?
        var createdAt: Date
        /// The bake flag (prompt 117) — NOT re-derivable (unlike `aspectRatio`): a dropped flag would
        /// lift the feed's stand-down and double-render the burned-in HR tile. Optional → old backups
        /// decode `nil` (= false).
        var isBakedRaw: Bool?
        /// How a baked video's time maps back to the recording (prompt 305). NOT re-derivable: the
        /// edit that made it is gone from the project after the bake. Optional → old backups
        /// decode `nil` (= no map, the behaviour from before the field).
        var bakeTimeMap: BakedTimeMap?
        /// Durable link handles (prompt 265) — the WHOLE point of carrying them is a restore onto
        /// another phone, where `localIdentifier` is dead and these are the only way back to the
        /// asset. Optional → old backups decode `nil`.
        var cloudIdentifier: String?
        var linkCapturedAt: Date?
        var linkDurationSec: Double?
        var linkPixelWidth: Int?
        var linkPixelHeight: Int?
        var linkFilename: String?

        init(_ m: SessionMedia) {
            id = m.id; sessionID = m.sessionID; localIdentifier = m.localIdentifier
            kindRaw = m.kindRaw; offsetSec = m.offsetSec; durationSec = m.durationSec
            addedManually = m.addedManually
            assignedExerciseID = m.assignedExerciseID; assignedSetIndex = m.assignedSetIndex
            assignmentSourceRaw = m.assignmentSourceRaw; assignedClimbUUID = m.assignedClimbUUID
            createdAt = m.createdAt
            isBakedRaw = m.isBakedRaw
            bakeTimeMap = m.bakeTimeMap
            cloudIdentifier = m.cloudIdentifier
            linkCapturedAt = m.linkCapturedAt; linkDurationSec = m.linkDurationSec
            linkPixelWidth = m.linkPixelWidth; linkPixelHeight = m.linkPixelHeight
            linkFilename = m.linkFilename
        }
        func make() -> SessionMedia {
            let media = SessionMedia(id: id, sessionID: sessionID, localIdentifier: localIdentifier,
                                     kind: .photo, offsetSec: offsetSec, durationSec: durationSec,
                                     addedManually: addedManually,
                                     assignedExerciseID: assignedExerciseID,
                                     assignedSetIndex: assignedSetIndex,
                                     assignedClimbUUID: assignedClimbUUID,
                                     createdAt: createdAt)
            media.kindRaw = kindRaw
            media.assignmentSourceRaw = assignmentSourceRaw
            media.isBakedRaw = isBakedRaw
            media.bakeTimeMap = bakeTimeMap
            media.cloudIdentifier = cloudIdentifier
            media.linkCapturedAt = linkCapturedAt; media.linkDurationSec = linkDurationSec
            media.linkPixelWidth = linkPixelWidth; media.linkPixelHeight = linkPixelHeight
            media.linkFilename = linkFilename
            return media
        }
        var sortKey: String { id.uuidString }
    }

    struct TimedExerciseCatalogRow: BackupRow {
        var id: UUID
        var name: String
        var categoryRaw: String
        var specData: Data?
        var createdAt: Date
        var lastUsedAt: Date?

        init(_ m: TimedExerciseCatalog) {
            id = m.id; name = m.name; categoryRaw = m.categoryRaw
            specData = m.specData; createdAt = m.createdAt; lastUsedAt = m.lastUsedAt
        }
        func make() -> TimedExerciseCatalog {
            let c = TimedExerciseCatalog(id: id, name: name, createdAt: createdAt, lastUsedAt: lastUsedAt)
            // Raw, not via the enum/spec init: stored bytes survive verbatim (the raws-stay-raw rule).
            c.categoryRaw = categoryRaw
            c.specData = specData
            return c
        }
        var sortKey: String { id.uuidString }
    }

    struct StudioProjectRow: BackupRow {
        var id: UUID
        var sessionID: UUID
        var title: String
        var aspectRaw: String
        var backgroundRaw: String
        var clips: [TimelineClip]
        var transitions: [StudioTransition]
        var overlays: [OverlayItem]
        var audioTracks: [AudioTrack]
        var hrOverlay: HROverlayConfig?
        var baseFrame: StudioFrameRect?
        /// Clips the user deleted from the timeline (prompt 296). Optional, so backups written
        /// before it (no such key) still decode.
        var removedMediaIDs: [UUID]?
        var createdAt: Date
        var updatedAt: Date

        init(_ m: StudioProject) {
            id = m.id; sessionID = m.sessionID; title = m.title
            aspectRaw = m.aspectRaw; backgroundRaw = m.backgroundRaw
            clips = m.clips; transitions = m.transitions
            overlays = m.overlays; audioTracks = m.audioTracks
            hrOverlay = m.hrOverlay; baseFrame = m.baseFrame
            removedMediaIDs = m.removedMediaIDs
            createdAt = m.createdAt; updatedAt = m.updatedAt
        }
        func make() -> StudioProject {
            let p = StudioProject(id: id, sessionID: sessionID, title: title,
                                  clips: clips, transitions: transitions,
                                  overlays: overlays, audioTracks: audioTracks,
                                  hrOverlay: hrOverlay, baseFrame: baseFrame,
                                  removedMediaIDs: removedMediaIDs,
                                  createdAt: createdAt)
            p.aspectRaw = aspectRaw
            p.backgroundRaw = backgroundRaw
            p.updatedAt = updatedAt   // the init pins it to createdAt
            return p
        }
        var sortKey: String { id.uuidString }
    }

    struct TipCalculationRow: BackupRow {
        var bill: Double
        var tipPct: Double
        var people: Int
        var tipAmount: Double
        var total: Double
        var date: Date

        init(_ m: TipCalculation) {
            bill = m.bill; tipPct = m.tipPct; people = m.people
            tipAmount = m.tipAmount; total = m.total; date = m.date
        }
        func make() -> TipCalculation {
            TipCalculation(bill: bill, tipPct: tipPct, people: people,
                           tipAmount: tipAmount, total: total, date: date)
        }
        var sortKey: String { "\(date.timeIntervalSinceReferenceDate)|\(bill)|\(people)" }
    }

    struct KilterLogEntryRow: BackupRow {
        var climbUUID: String
        var climbName: String
        var angle: Int
        var difficulty: Double
        var gradeLabel: String
        var statusRaw: String
        var attempts: Int
        var date: Date
        var sessionId: UUID?
        var startedAt: Date?
        var endedAt: Date?
        var attemptTimestamps: [Date]
        var note: String?

        init(_ m: KilterLogEntry) {
            climbUUID = m.climbUUID; climbName = m.climbName; angle = m.angle
            difficulty = m.difficulty; gradeLabel = m.gradeLabel; statusRaw = m.statusRaw
            attempts = m.attempts; date = m.date; sessionId = m.sessionId
            startedAt = m.startedAt; endedAt = m.endedAt
            attemptTimestamps = m.attemptTimestamps; note = m.note
        }
        func make() -> KilterLogEntry {
            let entry = KilterLogEntry(climbUUID: climbUUID, climbName: climbName, angle: angle,
                                       difficulty: difficulty, gradeLabel: gradeLabel,
                                       status: .attempt, attempts: attempts, date: date,
                                       sessionId: sessionId, startedAt: startedAt, endedAt: endedAt,
                                       attemptTimestamps: attemptTimestamps, note: note)
            entry.statusRaw = statusRaw   // raw, not via the enum — survive unknown values
            return entry
        }
        var sortKey: String { "\(date.timeIntervalSinceReferenceDate)|\(climbUUID)|\(angle)" }
    }

    struct KilterSessionRow: BackupRow {
        var id: UUID
        var startedAt: Date
        var endedAt: Date?
        var angle: Int
        var source: String
        var hrSeries: [HRPoint]
        var maxHR: Double?
        var restHR: Double?
        var metricsSourceRaw: String?
        var kcalEstimate: Double?
        // P4 history metadata — defaulted to nil so a PRE-CHANGE backup blob (with no such keys)
        // still decodes (the synthesized `Decodable` skips an absent optional with a default), exactly
        // mirroring the SwiftData lightweight migration on the @Model side.
        var title: String? = nil
        var notes: String? = nil
        var layoutId: Int? = nil

        init(_ m: KilterSession) {
            id = m.id; startedAt = m.startedAt; endedAt = m.endedAt
            angle = m.angle; source = m.source; hrSeries = m.hrSeries
            maxHR = m.maxHR; restHR = m.restHR
            metricsSourceRaw = m.metricsSourceRaw; kcalEstimate = m.kcalEstimate
            title = m.title; notes = m.notes; layoutId = m.layoutId
        }
        func make() -> KilterSession {
            KilterSession(id: id, startedAt: startedAt, endedAt: endedAt, angle: angle,
                          source: source, hrSeries: hrSeries, maxHR: maxHR, restHR: restHR,
                          metricsSourceRaw: metricsSourceRaw, kcalEstimate: kcalEstimate,
                          title: title, notes: notes, layoutId: layoutId)
        }
        var sortKey: String { id.uuidString }
    }

    struct KilterPlanRow: BackupRow {
        var id: UUID
        var createdAt: Date
        var angle: Int
        var layoutId: Int
        var workingDifficulty: Double?
        var workingGradeLabel: String?
        var title: String?
        var sessionId: UUID?
        var completedAt: Date?
        var optionsTargetCount: Int
        var optionsSendThreshold: Int
        var optionsPreferUnsent: Bool
        var optionsGradeOffset: Int
        var strategyRaw: String?
        var items: [KilterPlanItem]

        init(_ m: KilterPlan) {
            id = m.id; createdAt = m.createdAt; angle = m.angle; layoutId = m.layoutId
            workingDifficulty = m.workingDifficulty; workingGradeLabel = m.workingGradeLabel
            title = m.title; sessionId = m.sessionId; completedAt = m.completedAt
            optionsTargetCount = m.optionsTargetCount; optionsSendThreshold = m.optionsSendThreshold
            optionsPreferUnsent = m.optionsPreferUnsent; optionsGradeOffset = m.optionsGradeOffset
            strategyRaw = m.strategyRaw
            items = m.items
        }
        func make() -> KilterPlan {
            KilterPlan(id: id, createdAt: createdAt, angle: angle, layoutId: layoutId,
                       workingDifficulty: workingDifficulty, workingGradeLabel: workingGradeLabel,
                       title: title, sessionId: sessionId, completedAt: completedAt,
                       optionsTargetCount: optionsTargetCount, optionsSendThreshold: optionsSendThreshold,
                       optionsPreferUnsent: optionsPreferUnsent, optionsGradeOffset: optionsGradeOffset,
                       strategyRaw: strategyRaw, items: items)
        }
        var sortKey: String { id.uuidString }
    }

    struct KilterFavoriteRow: BackupRow {
        var climbUUID: String
        var addedAt: Date

        init(_ m: KilterFavorite) { climbUUID = m.climbUUID; addedAt = m.addedAt }
        func make() -> KilterFavorite { KilterFavorite(climbUUID: climbUUID, addedAt: addedAt) }
        var sortKey: String { climbUUID }
    }

    struct KilterLitEventRow: BackupRow {
        var climbUUID: String
        var climbName: String
        var gradeLabel: String
        var angle: Int
        var layoutId: Int
        var sizeId: Int
        var litAt: Date
        var wasConnected: Bool
        var sessionId: UUID?

        init(_ m: KilterLitEvent) {
            climbUUID = m.climbUUID; climbName = m.climbName; gradeLabel = m.gradeLabel
            angle = m.angle; layoutId = m.layoutId; sizeId = m.sizeId
            litAt = m.litAt; wasConnected = m.wasConnected; sessionId = m.sessionId
        }
        func make() -> KilterLitEvent {
            KilterLitEvent(climbUUID: climbUUID, climbName: climbName, gradeLabel: gradeLabel,
                           angle: angle, layoutId: layoutId, sizeId: sizeId, litAt: litAt,
                           wasConnected: wasConnected, sessionId: sessionId)
        }
        // Includes sessionId (+ sizeId + wasConnected) so two rows for the same climb+litAt+angle in
        // DIFFERENT sessions can't collide → a total, stable order, keeping the round-trip export
        // deterministic (F4 — the old key omitted sessionId, so cross-session rows tied).
        var sortKey: String {
            "\(litAt.timeIntervalSinceReferenceDate)|\(climbUUID)|\(angle)|\(sizeId)"
            + "|\(sessionId?.uuidString ?? "none")|\(wasConnected ? 1 : 0)"
        }
    }

    struct KilterCreatedClimbRow: BackupRow {
        var uuid: String
        var name: String
        var setterUsername: String
        var layoutId: Int
        var sizeId: Int
        var angle: Int
        var frames: String
        var edgeLeft: Int
        var edgeRight: Int
        var edgeBottom: Int
        var edgeTop: Int
        var isNoMatch: Bool
        var predictedGrade: Double?
        var source: String
        var modelId: String?
        var createdAt: Date

        init(_ m: KilterCreatedClimb) {
            uuid = m.uuid; name = m.name; setterUsername = m.setterUsername
            layoutId = m.layoutId; sizeId = m.sizeId; angle = m.angle; frames = m.frames
            edgeLeft = m.edgeLeft; edgeRight = m.edgeRight
            edgeBottom = m.edgeBottom; edgeTop = m.edgeTop
            isNoMatch = m.isNoMatch; predictedGrade = m.predictedGrade
            source = m.source; modelId = m.modelId; createdAt = m.createdAt
        }
        func make() -> KilterCreatedClimb {
            KilterCreatedClimb(uuid: uuid, name: name, setterUsername: setterUsername,
                               layoutId: layoutId, sizeId: sizeId, angle: angle, frames: frames,
                               edgeLeft: edgeLeft, edgeRight: edgeRight,
                               edgeBottom: edgeBottom, edgeTop: edgeTop,
                               isNoMatch: isNoMatch, predictedGrade: predictedGrade,
                               source: source, modelId: modelId, createdAt: createdAt)
        }
        var sortKey: String { uuid }
    }

    // MARK: Recap Feed rows (F0b)

    struct FeedActivityRow: BackupRow {
        var id: UUID
        var contentId: String
        var actorRef: String
        var verb: String
        var objectRef: String
        var objectKind: String
        var targetRef: String?
        var published: Date
        var visibility: String
        var audienceTo: [String]
        var foreignId: String
        var aggregationKey: String
        var updatedAt: Date
        var version: Int
        var schemaVersion: Int
        init(_ m: FeedActivity) {
            id = m.id; contentId = m.contentId; actorRef = m.actorRef; verb = m.verb
            objectRef = m.objectRef; objectKind = m.objectKind; targetRef = m.targetRef
            published = m.published; visibility = m.visibility; audienceTo = m.audienceTo
            foreignId = m.foreignId; aggregationKey = m.aggregationKey; updatedAt = m.updatedAt
            version = m.version; schemaVersion = m.schemaVersion
        }
        func make() -> FeedActivity {
            FeedActivity(id: id, contentId: contentId, actorRef: actorRef, verb: verb,
                         objectRef: objectRef, objectKind: objectKind, targetRef: targetRef,
                         published: published, visibility: visibility, audienceTo: audienceTo,
                         foreignId: foreignId, aggregationKey: aggregationKey, updatedAt: updatedAt,
                         version: version, schemaVersion: schemaVersion)
        }
        var sortKey: String { "\(published.timeIntervalSinceReferenceDate)|\(foreignId)|\(id.uuidString)" }
    }

    struct FeedReactionRow: BackupRow {
        var id: UUID
        var activityContentId: String
        var actorRef: String
        var typeRaw: String
        var value: String?
        var createdAt: Date
        init(_ m: FeedReaction) {
            id = m.id; activityContentId = m.activityContentId; actorRef = m.actorRef
            typeRaw = m.typeRaw; value = m.value; createdAt = m.createdAt
        }
        func make() -> FeedReaction {
            FeedReaction(id: id, activityContentId: activityContentId, actorRef: actorRef,
                         typeRaw: typeRaw, value: value, createdAt: createdAt)
        }
        var sortKey: String { "\(createdAt.timeIntervalSinceReferenceDate)|\(activityContentId)|\(id.uuidString)" }
    }

    struct FeedSaveItemRow: BackupRow {
        var id: UUID
        var activityContentId: String
        var collectionId: String
        var createdAt: Date
        init(_ m: FeedSaveItem) {
            id = m.id; activityContentId = m.activityContentId
            collectionId = m.collectionId; createdAt = m.createdAt
        }
        func make() -> FeedSaveItem {
            FeedSaveItem(id: id, activityContentId: activityContentId, collectionId: collectionId, createdAt: createdAt)
        }
        var sortKey: String { "\(createdAt.timeIntervalSinceReferenceDate)|\(activityContentId)|\(id.uuidString)" }
    }

    struct FeedShareEventRow: BackupRow {
        var id: UUID
        var activityContentId: String
        var channel: String
        var createdAt: Date
        init(_ m: FeedShareEvent) {
            id = m.id; activityContentId = m.activityContentId
            channel = m.channel; createdAt = m.createdAt
        }
        func make() -> FeedShareEvent {
            FeedShareEvent(id: id, activityContentId: activityContentId, channel: channel, createdAt: createdAt)
        }
        var sortKey: String { "\(createdAt.timeIntervalSinceReferenceDate)|\(channel)|\(id.uuidString)" }
    }

    // MARK: Wardrobe rows

    struct WardrobeItemRow: BackupRow {
        var id: UUID
        var name: String
        var categoryRaw: String
        var colorRaw: String
        var patternRaw: String
        var styleRaw: String
        var material: String
        var seasonsRaw: [String]
        var cost: Double?
        var isFavorite: Bool
        var isArchived: Bool
        var notes: String
        var createdAt: Date
        /// The cut-out photo bytes ride the backup (base64 in JSON) — a restored closet
        /// without its photos is not a restored closet.
        var imageData: Data?
        // Prompt-04/05/07 columns (wardrobe prompt 07 catch-up). These were added to the MODEL
        // without being mirrored here, so a restore silently dropped brand/size/link/prices,
        // the custom-value maps, and the cover role — the model-level tripwire only checks that
        // each @Model HAS a row, not that the row carries every column. All Optional so backup
        // files written before this row shipped still decode (missing key → nil → default).
        var brand: String?
        var sizeLabel: String?
        var productURL: String?
        var currentPrice: Double?
        var currentPriceCheckedAt: Date?
        var currentPriceCurrencyRaw: String?
        var categoryMapRaw: String?
        var colorMapRaw: String?
        var patternMapRaw: String?
        var styleMapRaw: String?
        var coverPhotoRoleRaw: String?

        init(_ m: WardrobeItem) {
            id = m.id; name = m.name; categoryRaw = m.categoryRaw; colorRaw = m.colorRaw
            patternRaw = m.patternRaw; styleRaw = m.styleRaw; material = m.material
            seasonsRaw = m.seasonsRaw; cost = m.cost
            isFavorite = m.isFavorite; isArchived = m.isArchived
            notes = m.notes; createdAt = m.createdAt; imageData = m.imageData
            brand = m.brand; sizeLabel = m.sizeLabel; productURL = m.productURL
            currentPrice = m.currentPrice; currentPriceCheckedAt = m.currentPriceCheckedAt
            currentPriceCurrencyRaw = m.currentPriceCurrencyRaw
            categoryMapRaw = m.categoryMapRaw; colorMapRaw = m.colorMapRaw
            patternMapRaw = m.patternMapRaw; styleMapRaw = m.styleMapRaw
            coverPhotoRoleRaw = m.coverPhotoRoleRaw
        }
        func make() -> WardrobeItem {
            let item = WardrobeItem(id: id, name: name, category: .top, color: .grey,
                                    material: material, cost: cost,
                                    isFavorite: isFavorite, isArchived: isArchived,
                                    notes: notes, createdAt: createdAt, imageData: imageData)
            // Raw, not via the enums — unrecognized stored values survive verbatim.
            item.categoryRaw = categoryRaw
            item.colorRaw = colorRaw
            item.patternRaw = patternRaw
            item.styleRaw = styleRaw
            item.seasonsRaw = seasonsRaw
            item.brand = brand ?? ""
            item.sizeLabel = sizeLabel ?? ""
            item.productURL = productURL ?? ""
            item.currentPrice = currentPrice
            item.currentPriceCheckedAt = currentPriceCheckedAt
            item.currentPriceCurrencyRaw = currentPriceCurrencyRaw ?? ""
            item.categoryMapRaw = categoryMapRaw ?? ""
            item.colorMapRaw = colorMapRaw ?? ""
            item.patternMapRaw = patternMapRaw ?? ""
            item.styleMapRaw = styleMapRaw ?? ""
            item.coverPhotoRoleRaw = coverPhotoRoleRaw ?? "front"
            return item
        }
        var sortKey: String { id.uuidString }
    }

    /// One extra garment photo (wardrobe prompt 04). The COVER is not here — it rides
    /// `WardrobeItemRow.imageData`, because the cover lives on `WardrobeItem`.
    struct WardrobePhotoRow: BackupRow {
        var id: UUID
        var itemID: UUID?
        var roleRaw: String
        var sortIndex: Int
        /// The master rides the backup; `thumbnailData` deliberately does NOT — derived data,
        /// regenerated on restore, exactly as prompt 03 established for the cover.
        var imageData: Data?
        var createdAt: Date

        init(_ m: WardrobePhoto) {
            id = m.id; itemID = m.itemID; roleRaw = m.roleRaw; sortIndex = m.sortIndex
            imageData = m.imageData; createdAt = m.createdAt
        }
        func make() -> WardrobePhoto {
            let p = WardrobePhoto(id: id, itemID: itemID, role: .detail, sortIndex: sortIndex,
                                  imageData: imageData, createdAt: createdAt)
            p.roleRaw = roleRaw   // raw, not via the enum — unrecognized values survive verbatim
            return p
        }
        var sortKey: String { id.uuidString }
    }

    /// A remembered custom dropdown value (wardrobe prompt 05).
    struct WardrobeVocabularyRow: BackupRow {
        var id: UUID
        var fieldRaw: String
        var value: String
        var mapsToRaw: String
        var useCount: Int
        var createdAt: Date

        init(_ m: WardrobeVocabulary) {
            id = m.id; fieldRaw = m.fieldRaw; value = m.value
            mapsToRaw = m.mapsToRaw; useCount = m.useCount; createdAt = m.createdAt
        }
        func make() -> WardrobeVocabulary {
            let v = WardrobeVocabulary(id: id, field: .brand, value: value,
                                       mapsToRaw: mapsToRaw, useCount: useCount, createdAt: createdAt)
            v.fieldRaw = fieldRaw   // raw, not via the enum — unrecognized values survive verbatim
            return v
        }
        var sortKey: String { id.uuidString }
    }

    /// One tidy-up rewrite, so the cleanup stays undoable across a backup/restore.
    struct WardrobeTidyEditRow: BackupRow {
        var id: UUID
        var batchID: UUID
        var itemID: UUID?
        var fieldRaw: String
        var oldValue: String
        var newValue: String
        var appliedAt: Date
        var isUndone: Bool

        init(_ m: WardrobeTidyEdit) {
            id = m.id; batchID = m.batchID; itemID = m.itemID; fieldRaw = m.fieldRaw
            oldValue = m.oldValue; newValue = m.newValue
            appliedAt = m.appliedAt; isUndone = m.isUndone
        }
        func make() -> WardrobeTidyEdit {
            WardrobeTidyEdit(id: id, batchID: batchID, itemID: itemID, fieldRaw: fieldRaw,
                             oldValue: oldValue, newValue: newValue,
                             appliedAt: appliedAt, isUndone: isUndone)
        }
        var sortKey: String { id.uuidString }
    }

    struct WearEventRow: BackupRow {
        var id: UUID
        var itemID: UUID?
        var outfitID: UUID?
        var wornOn: Date

        init(_ m: WearEvent) { id = m.id; itemID = m.itemID; outfitID = m.outfitID; wornOn = m.wornOn }
        func make() -> WearEvent { WearEvent(id: id, itemID: itemID, outfitID: outfitID, wornOn: wornOn) }
        var sortKey: String { "\(wornOn.timeIntervalSinceReferenceDate)|\(id.uuidString)" }
    }

    struct WardrobeOutfitRow: BackupRow {
        var id: UUID
        var title: String
        var occasionRaw: String
        var tempBandRaw: String
        var seasonRaw: String
        var rationale: String
        var itemIDs: [UUID]
        var slotRolesRaw: [String]
        var isFavorite: Bool
        var createdAt: Date
        var lastWornAt: Date?
        var sourceRaw: String

        init(_ m: WardrobeOutfit) {
            id = m.id; title = m.title; occasionRaw = m.occasionRaw
            tempBandRaw = m.tempBandRaw; seasonRaw = m.seasonRaw; rationale = m.rationale
            itemIDs = m.itemIDs; slotRolesRaw = m.slotRolesRaw
            isFavorite = m.isFavorite; createdAt = m.createdAt
            lastWornAt = m.lastWornAt; sourceRaw = m.sourceRaw
        }
        func make() -> WardrobeOutfit {
            let o = WardrobeOutfit(id: id, title: title, occasion: .casualWeekend,
                                   tempBand: .mild, season: .spring, rationale: [],
                                   slots: [], isFavorite: isFavorite,
                                   createdAt: createdAt, lastWornAt: lastWornAt, sourceRaw: sourceRaw)
            o.occasionRaw = occasionRaw
            o.tempBandRaw = tempBandRaw
            o.seasonRaw = seasonRaw
            o.rationale = rationale
            o.itemIDs = itemIDs
            o.slotRolesRaw = slotRolesRaw
            return o
        }
        var sortKey: String { id.uuidString }
    }

    struct FeedOutboxEntryRow: BackupRow {
        var id: UUID
        var activityContentId: String
        var opRaw: String
        var createdAt: Date
        var attempts: Int
        init(_ m: FeedOutboxEntry) {
            id = m.id; activityContentId = m.activityContentId
            opRaw = m.opRaw; createdAt = m.createdAt; attempts = m.attempts
        }
        func make() -> FeedOutboxEntry {
            FeedOutboxEntry(id: id, activityContentId: activityContentId, opRaw: opRaw, createdAt: createdAt, attempts: attempts)
        }
        var sortKey: String { "\(createdAt.timeIntervalSinceReferenceDate)|\(opRaw)|\(id.uuidString)" }
    }

    // MARK: Festival rows

    struct FestivalLineupRow: BackupRow {
        var id: UUID
        var packID: String
        var name: String
        var location: String
        var startDate: String
        var endDate: String
        var utcOffsetSeconds: Int
        var stageCount: Int
        var setCount: Int
        var sourceLabel: String
        var installedAt: Date
        /// The verbatim `.fpack` bytes ride the backup (base64 in JSON — a lineup is tens of KB);
        /// a restored festival without its schedule is not a restored festival.
        var fpackData: Data
        /// The user's lineup edits (prompt 232); optional so older blobs decode.
        var editsData: Data?

        init(_ m: FestivalLineup) {
            id = m.id; packID = m.packID; name = m.name; location = m.location
            startDate = m.startDate; endDate = m.endDate; utcOffsetSeconds = m.utcOffsetSeconds
            stageCount = m.stageCount; setCount = m.setCount; sourceLabel = m.sourceLabel
            installedAt = m.installedAt; fpackData = m.fpackData
            editsData = m.editsData.isEmpty ? nil : m.editsData
        }
        func make() -> FestivalLineup {
            let lineup = FestivalLineup(id: id, packID: packID, name: name, location: location,
                                        startDate: startDate, endDate: endDate,
                                        utcOffsetSeconds: utcOffsetSeconds,
                                        stageCount: stageCount, setCount: setCount,
                                        sourceLabel: sourceLabel, installedAt: installedAt,
                                        fpackData: fpackData)
            lineup.editsData = editsData ?? Data()
            return lineup
        }
        var sortKey: String { id.uuidString }
    }

    struct FestivalStarRow: BackupRow {
        var id: UUID
        var packID: String
        var setID: UUID
        var createdAt: Date

        init(_ m: FestivalStar) { id = m.id; packID = m.packID; setID = m.setID; createdAt = m.createdAt }
        func make() -> FestivalStar {
            FestivalStar(id: id, packID: packID, setID: setID, createdAt: createdAt)
        }
        var sortKey: String { "\(packID)|\(setID.uuidString)|\(id.uuidString)" }
    }

    struct FestivalAttendanceRow: BackupRow {
        var id: UUID
        var packID: String
        var setID: UUID
        var artist: String
        var stage: String
        var sessionID: UUID
        var startedAt: Date
        var endedAt: Date?
        /// Prompt 232; optional so older blobs decode.
        var autoMoved: Bool?

        init(_ m: FestivalAttendance) {
            id = m.id; packID = m.packID; setID = m.setID; artist = m.artist; stage = m.stage
            sessionID = m.sessionID; startedAt = m.startedAt; endedAt = m.endedAt
            autoMoved = m.autoMoved ? true : nil
        }
        func make() -> FestivalAttendance {
            let row = FestivalAttendance(id: id, packID: packID, setID: setID, artist: artist, stage: stage,
                                         sessionID: sessionID, startedAt: startedAt, endedAt: endedAt)
            row.autoMoved = autoMoved ?? false
            return row
        }
        var sortKey: String { "\(startedAt.timeIntervalSinceReferenceDate)|\(id.uuidString)" }
    }

    struct FestivalNightStretchRow: BackupRow {
        var id: UUID
        var packID: String
        var sessionID: UUID
        var kindRaw: String
        var startedAt: Date
        var endedAt: Date?

        init(_ m: FestivalNightStretch) {
            id = m.id; packID = m.packID; sessionID = m.sessionID; kindRaw = m.kindRaw
            startedAt = m.startedAt; endedAt = m.endedAt
        }
        func make() -> FestivalNightStretch {
            let row = FestivalNightStretch(id: id, packID: packID, sessionID: sessionID, kind: .rest,
                                           startedAt: startedAt, endedAt: endedAt)
            row.kindRaw = kindRaw
            return row
        }
        var sortKey: String { "\(startedAt.timeIntervalSinceReferenceDate)|\(id.uuidString)" }
    }

    struct FestivalClipTagRow: BackupRow {
        var id: UUID
        var packID: String
        var setID: UUID
        var artist: String
        var stage: String
        var mediaID: UUID
        var sessionID: UUID
        var confidence: Double
        var reason: String
        var sourceRaw: String
        var createdAt: Date

        init(_ m: FestivalClipTag) {
            id = m.id; packID = m.packID; setID = m.setID; artist = m.artist; stage = m.stage
            mediaID = m.mediaID; sessionID = m.sessionID; confidence = m.confidence
            reason = m.reason; sourceRaw = m.sourceRaw; createdAt = m.createdAt
        }
        func make() -> FestivalClipTag {
            let tag = FestivalClipTag(id: id, packID: packID, setID: setID, artist: artist,
                                      stage: stage, mediaID: mediaID, sessionID: sessionID,
                                      confidence: confidence, reason: reason,
                                      source: .auto, createdAt: createdAt)
            tag.sourceRaw = sourceRaw   // restore the RAW verbatim (unknown raws stay unknown)
            return tag
        }
        var sortKey: String { "\(createdAt.timeIntervalSinceReferenceDate)|\(id.uuidString)" }
    }

    // MARK: Household rows

    struct HouseholdRow: BackupRow {
        var id: UUID
        var name: String
        var myDeviceID: UUID
        var myMemberID: UUID
        var createdAt: Date
        /// Optional → P1-era backups decode (no key yet, still in the household).
        var key: Data?
        var leftAt: Date?

        init(_ m: Household) {
            id = m.id; name = m.name; myDeviceID = m.myDeviceID; myMemberID = m.myMemberID; createdAt = m.createdAt
            key = m.key.isEmpty ? nil : m.key
            leftAt = m.leftAt
        }
        func make() -> Household {
            Household(id: id, name: name, myDeviceID: myDeviceID, myMemberID: myMemberID, createdAt: createdAt,
                      key: key ?? Data(), leftAt: leftAt)
        }
        var sortKey: String { "\(createdAt.timeIntervalSinceReferenceDate)|\(id.uuidString)" }
    }

    struct HouseholdOpRecordRow: BackupRow {
        var id: UUID
        var householdID: UUID
        var opID: UUID
        var deviceID: UUID
        var seq: Int
        var at: Date
        /// The op's wire JSON, kept verbatim (an op from a newer app version survives a round trip).
        var payload: Data

        init(_ m: HouseholdOpRecord) {
            id = m.id; householdID = m.householdID; opID = m.opID; deviceID = m.deviceID
            seq = m.seq; at = m.at; payload = m.payload
        }
        func make() -> HouseholdOpRecord {
            HouseholdOpRecord(id: id, householdID: householdID, opID: opID, deviceID: deviceID,
                              seq: seq, at: at, payload: payload)
        }
        var sortKey: String { "\(householdID.uuidString)|\(deviceID.uuidString)|\(String(format: "%09d", seq))|\(id.uuidString)" }
    }

    struct HouseholdPeerRow: BackupRow {
        var id: UUID
        var householdID: UUID
        var deviceID: UUID
        var memberID: UUID?
        var name: String
        var platform: String
        var lastSyncedAt: Date
        var ackedSeq: Int

        init(_ m: HouseholdPeer) {
            id = m.id; householdID = m.householdID; deviceID = m.deviceID; memberID = m.memberID; name = m.name
            platform = m.platform; lastSyncedAt = m.lastSyncedAt; ackedSeq = m.ackedSeq
        }
        func make() -> HouseholdPeer {
            HouseholdPeer(id: id, householdID: householdID, deviceID: deviceID, memberID: memberID, name: name,
                          platform: platform, lastSyncedAt: lastSyncedAt, ackedSeq: ackedSeq)
        }
        var sortKey: String { "\(householdID.uuidString)|\(deviceID.uuidString)|\(id.uuidString)" }
    }

    struct ClipOverlayDefaultsRow: BackupRow {
        var id: UUID
        var styleData: Data
        var updatedAt: Date

        init(_ m: ClipOverlayDefaults) { id = m.id; styleData = m.styleData; updatedAt = m.updatedAt }
        func make() -> ClipOverlayDefaults { ClipOverlayDefaults(id: id, styleData: styleData, updatedAt: updatedAt) }
        var sortKey: String { "\(updatedAt.timeIntervalSinceReferenceDate)|\(id.uuidString)" }
    }

    struct LibraryEntryRow: BackupRow {
        var id: UUID
        var activityKeyRaw: String
        var isPinned: Bool
        var isHidden: Bool
        var updatedAt: Date
        // Created activities (prompt 186) — Optional, so prompt-185 backups decode.
        var templateData: Data?
        var createdAt: Date?

        init(_ m: LibraryEntry) {
            id = m.id; activityKeyRaw = m.activityKeyRaw; isPinned = m.isPinned; isHidden = m.isHidden
            updatedAt = m.updatedAt; templateData = m.templateData; createdAt = m.createdAt
        }
        func make() -> LibraryEntry {
            // Raw key, not via ActivityKey: stored bytes survive verbatim (the raws-stay-raw rule).
            let e = LibraryEntry(id: id, key: ActivityKey(exerciseId: "x", nameKey: ""), isPinned: isPinned,
                                 isHidden: isHidden, updatedAt: updatedAt)
            e.activityKeyRaw = activityKeyRaw
            e.templateData = templateData
            e.createdAt = createdAt
            return e
        }
        var sortKey: String { id.uuidString }
    }
}
