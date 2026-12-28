import XCTest
@testable import Snappet

/// Unit tests for the timer voice's pure rules (prompt 349): which voices are offered and in what order, how
/// a saved choice is read back, the row's text, and the speaking rate. No synthesizer, no device.
final class CueVoiceTests: XCTestCase {

    private func voice(_ id: String, _ name: String, _ language: String = "en-US",
                       _ quality: CueVoice.Quality = .standard) -> CueVoice.Option {
        CueVoice.Option(id: id, name: name, language: language, quality: quality)
    }

    private var defaults: UserDefaults!
    private let suite = "CueVoiceTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // MARK: - The list

    func testLanguageCodeIsThePartBeforeTheRegion() {
        XCTAssertEqual(CueVoice.languageCode("en-US"), "en")
        XCTAssertEqual(CueVoice.languageCode("en_GB"), "en")
        XCTAssertEqual(CueVoice.languageCode("DE"), "de")
    }

    func testOnlyVoicesInThePhonesLanguageAreOffered() {
        let all = [voice("a", "Samantha"), voice("b", "Anna", "de-DE"), voice("c", "Daniel", "en-GB")]
        XCTAssertEqual(CueVoice.options(from: all, preferredLanguage: "en-US").map(\.id), ["a", "c"])
        XCTAssertEqual(CueVoice.options(from: all, preferredLanguage: "de-DE").map(\.id), ["b"])
        XCTAssertTrue(CueVoice.options(from: all, preferredLanguage: "fr-FR").isEmpty)
    }

    func testTheMostNaturalVoicesComeFirstThenThePhonesRegionThenByName() {
        let all = [voice("std-us", "Samantha"),
                   voice("std-gb", "Arthur", "en-GB"),
                   voice("enh-gb", "Daniel (Enhanced)", "en-GB", .enhanced),
                   voice("prem-us", "Zoe (Premium)", "en-US", .premium),
                   voice("enh-us", "Evan (Enhanced)", "en-US", .enhanced),
                   voice("std-us2", "Aaron")]
        XCTAssertEqual(CueVoice.options(from: all, preferredLanguage: "en-US").map(\.id),
                       ["prem-us", "enh-us", "enh-gb", "std-us2", "std-us", "std-gb"])
    }

    func testAVoiceListedTwiceIsOfferedOnce() {
        let all = [voice("a", "Samantha"), voice("a", "Samantha")]
        XCTAssertEqual(CueVoice.options(from: all, preferredLanguage: "en-US").count, 1)
    }

    // MARK: - The saved choice

    func testNothingSavedShowsSystemDefault() {
        XCTAssertEqual(CueVoice.selection(saved: "", available: [voice("a", "Samantha")]), CueVoice.systemDefaultID)
    }

    func testASavedVoiceThatIsInstalledIsShown() {
        XCTAssertEqual(CueVoice.selection(saved: "a", available: [voice("a", "Samantha")]), "a")
    }

    func testASavedVoiceThatWasRemovedShowsSystemDefault() {
        XCTAssertEqual(CueVoice.selection(saved: "gone", available: [voice("a", "Samantha")]),
                       CueVoice.systemDefaultID)
    }

    func testTheChoiceLoadsAsDefaultVoiceAndNormalSpeedWhenUnset() {
        XCTAssertEqual(CueVoice.Choice.load(defaults), CueVoice.Choice(voiceID: nil, speed: .normal))
    }

    func testTheChoiceLoadsWhatWasSaved() {
        defaults.set("com.apple.voice.premium.en-US.Zoe", forKey: CueVoice.voiceKey)
        defaults.set(CueVoice.Speed.faster.rawValue, forKey: CueVoice.speedKey)
        XCTAssertEqual(CueVoice.Choice.load(defaults),
                       CueVoice.Choice(voiceID: "com.apple.voice.premium.en-US.Zoe", speed: .faster))
    }

    func testAnEmptyVoiceOrAnUnknownSpeedFallsBack() {
        defaults.set("", forKey: CueVoice.voiceKey)
        defaults.set("warp", forKey: CueVoice.speedKey)
        XCTAssertEqual(CueVoice.Choice.load(defaults), CueVoice.Choice(voiceID: nil, speed: .normal))
    }

    // MARK: - The row's text

    func testTheSystemsQualitySuffixIsNotSaidTwice() {
        XCTAssertEqual(CueVoice.plainName(voice("a", "Ava (Premium)", "en-US", .premium)), "Ava")
        XCTAssertEqual(CueVoice.plainName(voice("a", "Daniel (Enhanced)", "en-GB", .enhanced)), "Daniel")
        XCTAssertEqual(CueVoice.plainName(voice("a", "Samantha")), "Samantha")
    }

    func testTheTitleIsNameQualityLanguage() {
        let name: (String) -> String? = { $0 == "en-US" ? "English (United States)" : nil }
        XCTAssertEqual(CueVoice.title(voice("a", "Ava (Premium)", "en-US", .premium), languageName: name),
                       "Ava · Premium · English (United States)")
        XCTAssertEqual(CueVoice.title(voice("a", "Samantha"), languageName: name),
                       "Samantha · English (United States)")
        XCTAssertEqual(CueVoice.title(voice("a", "Daniel", "en-GB"), languageName: name), "Daniel")
    }

    // MARK: - Speed

    func testNormalIsTheSystemsRateAndTheOthersAreEitherSideOfIt() {
        XCTAssertEqual(CueVoice.rate(.normal, defaultRate: 0.5, minimum: 0, maximum: 1), 0.5)
        XCTAssertLessThan(CueVoice.rate(.slower, defaultRate: 0.5, minimum: 0, maximum: 1), 0.5)
        XCTAssertGreaterThan(CueVoice.rate(.faster, defaultRate: 0.5, minimum: 0, maximum: 1), 0.5)
    }

    func testTheRateStaysInsideWhatTheSynthesizerAccepts() {
        XCTAssertEqual(CueVoice.rate(.faster, defaultRate: 0.95, minimum: 0, maximum: 1), 1)
        XCTAssertEqual(CueVoice.rate(.slower, defaultRate: 0.1, minimum: 0.2, maximum: 1), 0.2)
    }

    func testTheSampleIsARealTimerLine() {
        XCTAssertEqual(CueVoice.sampleLine, "Time's up. Next up, Cat stretch.")
    }

    // MARK: - Quiet while the camera is open (review of prompts 346-350)

    @MainActor
    func testTheServiceIsQuietWhileAnyoneAsksAndSpeaksAgainWhenAllHaveLetGo() {
        let service = SpokenCueService()
        XCTAssertFalse(service.isQuiet)
        service.setQuiet(true, for: "camera")
        service.setQuiet(true, for: "other")
        service.setQuiet(false, for: "camera")
        XCTAssertTrue(service.isQuiet, "one reason still holds")
        service.setQuiet(false, for: "other")
        XCTAssertFalse(service.isQuiet)
        service.setQuiet(false, for: "never-asked")
        XCTAssertFalse(service.isQuiet)
    }
}
