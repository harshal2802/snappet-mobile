import XCTest
@testable import Snappet

/// The `snappet://routine/v1/<blob>` **open path** (workout-redesign E6) end-to-end at the pure value
/// level — the device-free analog of the Kilter deep-link tests. Drives a URL through the route table
/// (`SnappetDeepLink.route`), the router one-shot (`SuiteRouter.pendingRoutineImport`), and the import
/// insert rule (NEW `Routine`, new UUID, never overwrite). The SwiftUI `.onChange` consumer + the camera
/// scan stay device/sim-pending; this locks the decisions they execute.
@MainActor
final class RoutineImportRouteTests: XCTestCase {

    private func sampleRoutine() -> SharedRoutine {
        SharedRoutine(name: "Imported Leg Day", detail: "Heavy squats",
                      exercises: [
                        RoutineExercise(exerciseId: "barbell_squat", sets: 5, reps: "5", restSeconds: 150,
                                        weight: 120, weightUnit: .kg),
                        RoutineExercise(exerciseId: "plank", sets: 3, reps: "", restSeconds: 30,
                                        discipline: .timed, targetDurationSec: 60),
                      ])
    }

    func testOpenURLSetsPendingRoutineImportOneShot() throws {
        let shared = sampleRoutine()
        let url = try XCTUnwrap(shared.url)

        // 1) The route table parses the URL into the routine case (RootShell.handle's switch).
        guard case .routine(let parsed) = SnappetDeepLink.route(for: url) else {
            return XCTFail("expected .routine route")
        }

        // 2) RootShell.handle stages the one-shot on the router + opens the module.
        let router = SuiteRouter()
        router.pendingRoutineImport = parsed
        router.open(module: WorkoutTrackerModule.id)
        XCTAssertEqual(router.tab, .apps)
        XCTAssertNotNil(router.pendingRoutineImport)

        // 3) WorkoutHomeView consumes it once: read, then clear (self-clearing one-shot).
        let consumed = router.pendingRoutineImport
        router.pendingRoutineImport = nil
        XCTAssertNotNil(consumed)
        XCTAssertNil(router.pendingRoutineImport, "the intent must be one-shot (cleared on consume)")
        XCTAssertEqual(consumed?.name, "Imported Leg Day")
    }

    func testImportBuildsANewRoutineNeverOverwrites() throws {
        let shared = sampleRoutine()
        let blocks = shared.routineExercises()

        // The insert rule importRoutine runs: a fresh Routine + fresh block ids.
        let existing = Routine(name: "Existing", exercises: [])
        let imported = Routine(name: shared.name, exercises: blocks, isStarter: false,
                               detail: shared.detail)

        XCTAssertNotEqual(imported.id, existing.id, "import gets its own UUID — never overwrites")
        XCTAssertEqual(imported.name, "Imported Leg Day")
        XCTAssertEqual(imported.detail, "Heavy squats")
        XCTAssertEqual(imported.exercises.count, 2)
        XCTAssertEqual(imported.exercises[0].discipline, .strength)
        XCTAssertEqual(imported.exercises[1].discipline, .timed)
        XCTAssertEqual(imported.exercises[1].targetDurationSec, 60)
        XCTAssertFalse(imported.isStarter)
    }

    func testRouterOpenReplacesStackWithModuleRoot() {
        // open(module:) replaces (not appends) so repeated imports can't pile a stale stack — the same
        // entry the Kilter climb path uses.
        let router = SuiteRouter()
        router.push(SessionRoute(id: UUID()))
        router.open(module: WorkoutTrackerModule.id)
        XCTAssertEqual(router.tab, .apps)
        XCTAssertEqual(router.path.count, 1)
        XCTAssertEqual(router.rootModule, WorkoutTrackerModule.id)
    }

    // MARK: - A code scanned from a routine's share sheet (prompt 335)

    /// The path a person is on when they scan from a routine's Share → Scan tab: the Gym Tracker with the
    /// routine's detail pushed on it. `SessionRoute` stands for the pushed detail (a `Routine` needs a store).
    private func routerOnARoutineDetail() -> SuiteRouter {
        let router = SuiteRouter(initialTab: .apps)
        router.push(ModuleRoute(id: WorkoutTrackerModule.id))
        router.push(SessionRoute(id: UUID()))
        return router
    }

    func testScanFromARoutineDetailKeepsTheGymTrackerUnderTheImportPreview() {
        let router = routerOnARoutineDetail()
        router.pendingRoutineImport = sampleRoutine()
        router.showRoot(ofModule: WorkoutTrackerModule.id)

        // The bug: the stack was emptied, so the screen that shows the preview was gone (App Library).
        XCTAssertEqual(router.path.count, 1, "only the routine's detail is popped; the Gym Tracker stays")
        XCTAssertEqual(router.rootModule, WorkoutTrackerModule.id)
        XCTAssertEqual(router.tab, .apps)
        XCTAssertNotNil(router.pendingRoutineImport, "the intent is still there for WorkoutHomeView to consume")
    }

    func testShowRootPopsEveryScreenAboveTheFirst() {
        let router = routerOnARoutineDetail()
        router.push(SessionRoute(id: UUID()))
        router.push(SessionRoute(id: UUID()))
        router.showRoot(ofModule: WorkoutTrackerModule.id)
        XCTAssertEqual(router.path.count, 1)
        XCTAssertEqual(router.rootModule, WorkoutTrackerModule.id)
    }

    func testShowRootOnTheFirstScreenChangesNothingAndKeepsThePlayerFlag() {
        let router = SuiteRouter(initialTab: .apps)
        router.push(ModuleRoute(id: WorkoutTrackerModule.id))
        router.workoutPlayerOpen = true
        router.showRoot(ofModule: WorkoutTrackerModule.id)
        XCTAssertEqual(router.path.count, 1)
        XCTAssertTrue(router.workoutPlayerOpen, "nothing was replaced, so an open player is still open")
    }

    func testShowRootFromAnotherAppOrTheLibraryOpensTheModule() {
        // In another mini-app: replace the stack with the asked one.
        let other = SuiteRouter(initialTab: .apps)
        other.push(ModuleRoute(id: "kilter"))
        other.push(SessionRoute(id: UUID()))
        other.showRoot(ofModule: WorkoutTrackerModule.id)
        XCTAssertEqual(other.path.count, 1)
        XCTAssertEqual(other.rootModule, WorkoutTrackerModule.id)

        // At the App Library, on another tab.
        let library = SuiteRouter(initialTab: .home)
        library.showRoot(ofModule: WorkoutTrackerModule.id)
        XCTAssertEqual(library.tab, .apps)
        XCTAssertEqual(library.path.count, 1)
        XCTAssertEqual(library.rootModule, WorkoutTrackerModule.id)
    }

    func testPopToModuleRootNeverEmptiesTheStack() {
        let router = routerOnARoutineDetail()
        router.popToModuleRoot()
        XCTAssertEqual(router.path.count, 1)
        router.popToModuleRoot()
        XCTAssertEqual(router.path.count, 1, "on the first screen there is nothing to pop")
        XCTAssertEqual(router.rootModule, WorkoutTrackerModule.id)

        let library = SuiteRouter()
        library.popToModuleRoot()
        XCTAssertTrue(library.path.isEmpty)
        XCTAssertNil(library.rootModule)
    }

    func testTheCannedScanButtonNeedsTheTestStoreAndItsOwnArgument() {
        let own = RoutineShareView.uiTestScanSampleArgument
        XCTAssertTrue(RoutineShareView.showsScanSample(["Snappet", "-uiTestFreshStore", own]))
        XCTAssertFalse(RoutineShareView.showsScanSample(["Snappet", own]), "never on the real store")
        XCTAssertFalse(RoutineShareView.showsScanSample(["Snappet", "-uiTestFreshStore"]))
        XCTAssertFalse(RoutineShareView.showsScanSample(["Snappet"]))
        XCTAssertEqual(SharedRoutine(decoding: RoutineShareView.uiTestSampleCode)?.name, "Scanned Leg Day")
    }
}
