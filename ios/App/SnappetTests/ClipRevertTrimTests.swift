import XCTest
@testable import Snappet

/// Prompt 326: a trim set on a "Save to original" video, after that video is reverted in Photos.
/// `ClipBakePlan.trimAfterRevert`: a clip not trimmed after its bake gets the whole restored video;
/// once either edge moved, both edges keep their moments of the recording.
final class ClipRevertTrimTests: XCTestCase {

    private func segment(_ rendition: Double, _ source: Double, _ speed: Double = 1) -> BakedTimeMap.Segment {
        .init(renditionStartSec: rendition, sourceStartSec: source, speed: speed)
    }

    /// The map a bake of these parts of a 40 s recording stores (the bake's own function).
    private func bake(_ parts: [(from: Double, to: Double?, speed: Double)]) throws -> BakedTimeMap {
        let clips = parts.enumerated().map { i, p in
            TimelineClip(sessionMediaID: nil, localIdentifier: "A", isPhoto: false, order: i,
                         trimStart: p.from, trimEnd: p.to, speed: p.speed)
        }
        return try XCTUnwrap(ClipBakePlan.timeMap(
            parts: clips, sourceDurations: Dictionary(uniqueKeysWithValues: clips.map { ($0.id, 40.0) }),
            transitions: []))
    }

    private func revert(_ map: BakedTimeMap, start: Double, end: Double? = nil,
                        restored: BakedTimeMap? = nil, restoredLength: Double? = 40) -> ClipBakePlan.RevertedTrim {
        ClipBakePlan.trimAfterRevert(trimStart: start, trimEnd: end, bakedMap: map,
                                     bakedLengthSec: map.renditionDurationSec, restored: restored,
                                     restoredLengthSec: restoredLength)
    }

    private func assertTrim(_ t: ClipBakePlan.RevertedTrim, _ start: Double, _ end: Double?,
                            _ fit: ClipBakePlan.RevertedTrim.Fit,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(t.trimStart, start, accuracy: 1e-6, "start", file: file, line: line)
        if let end {
            XCTAssertEqual(try XCTUnwrap(t.trimEnd, file: file, line: line), end, accuracy: 1e-6, "end",
                           file: file, line: line)
        } else {
            XCTAssertNil(t.trimEnd, "to the end", file: file, line: line)
        }
        XCTAssertEqual(t.fit, fit, file: file, line: line)
        XCTAssertEqual(t.needsNote, fit == .cleared, file: file, line: line)
    }

    // MARK: The phone's case (prompt 319, item 10)

    /// 40 s clip, 10 s cut off the start and saved to the original: the baked video is 30 s and
    /// starts at second 10. A 5 s start trim on it is second 15 of the recording, and the kept
    /// range ends where the recording ends.
    func testAStartTrimOnAStartTrimmedBakeIsTheSameMomentOfTheRecording() throws {
        let map = try bake([(10, nil, 1)])
        XCTAssertEqual(map.segments, [segment(0, 10)])
        assertTrim(revert(map, start: 5), 15, nil, .kept)
        // the same moment, read through the clock: 5 s into the baked video = 15 s into the recording
        XCTAssertEqual(ClipCaptureClock(offsetSec: 60, timeMap: map).captureTime(renditionTime: 5),
                       ClipCaptureClock(offsetSec: 60).captureTime(renditionTime: 15))
        // both edges trimmed: both keep their moments, the clip is as long as before
        assertTrim(revert(map, start: 5, end: 20), 15, 30, .kept)
    }

    /// A clip not trimmed after its bake keeps the whole restored video: the revert undoes what
    /// the bake cut, as before this prompt. No note.
    func testAnUntrimmedBakedClipGetsTheWholeRecordingBack() throws {
        for map in [try bake([(10, nil, 1)]), try bake([(0, nil, 2)]), try bake([(0, 10, 1), (20, nil, 1)])] {
            assertTrim(revert(map, start: 0), 0, nil, .whole)
            assertTrim(revert(map, start: 0, end: map.renditionDurationSec), 0, nil, .whole)
            assertTrim(revert(map, start: 0.005, end: nil), 0, nil, .whole)
        }
    }

    // MARK: Speed

    /// Baked at 2×: the 20 s video plays the 40 s recording. 2…10 of it is 4…20 of the recording:
    /// both moments are kept; the clip now plays them at the recording's rate (16 s, not 8 s).
    func testATrimOnADoubleSpeedBakeKeepsItsMomentsAtTheRecordingsRate() throws {
        let map = try bake([(0, nil, 2)])
        XCTAssertEqual(map.segments, [segment(0, 0, 2)])
        assertTrim(revert(map, start: 2, end: 10), 4, 20, .kept)
        assertTrim(revert(map, start: 2), 4, nil, .kept)
        assertTrim(revert(map, start: 0, end: 10), 0, 20, .kept)
        // slow motion: 0.5× of 8…12 is a 8 s video; its 2…6 is 9…11 of the recording
        let slow = try bake([(8, 12, 0.5)])
        assertTrim(revert(slow, start: 2, end: 6), 9, 11, .kept)
    }

    // MARK: Joined and cut

    /// 0…10 and 20…40 joined: the baked video is 30 s, its second 10 is second 20 of the recording.
    func testTrimsOnJoinedPartsKeepTheirMomentsAndTheCutComesBack() throws {
        let map = try bake([(0, 10, 1), (20, nil, 1)])
        XCTAssertEqual(map.segments, [segment(0, 0), segment(10, 20)])
        assertTrim(revert(map, start: 2, end: 8), 2, 8, .kept)        // inside the first part
        assertTrim(revert(map, start: 12, end: 20), 22, 30, .kept)    // inside the second
        // across the join: both edges keep their moments; the cut 10…20 is inside the range again
        assertTrim(revert(map, start: 5, end: 15), 5, 25, .kept)
        // an edge exactly on the join: a start there is the second part's first frame, an end
        // there the first part's last
        assertTrim(revert(map, start: 10), 20, nil, .kept)
        assertTrim(revert(map, start: 0, end: 10), 0, 10, .kept)
    }

    /// A split after the bake gives two parts that meet: after the revert they still meet, and
    /// the first still starts where the baked video started (second 10).
    func testTwoPartsSplitOnTheBakedVideoStillMeet() throws {
        let map = try bake([(10, nil, 1)])
        let first = revert(map, start: 0, end: 12)
        let second = revert(map, start: 12)
        assertTrim(first, 10, 22, .kept)
        assertTrim(second, 22, nil, .kept)
    }

    /// Only the end trimmed, on a plain start-trim bake: the start stays at second 10 (the bake's
    /// cut does not come back), so the clip keeps its length and its slot. A start trim of 0.02
    /// and one of 0 land 0.02 s apart, not 10 s.
    func testOneMovedEdgeKeepsTheOtherEdgesMomentToo() throws {
        let map = try bake([(10, nil, 1)])
        let endOnly = revert(map, start: 0, end: 20)
        assertTrim(endOnly, 10, 30, .kept)
        XCTAssertEqual(try XCTUnwrap(endOnly.trimEnd) - endOnly.trimStart, 20, accuracy: 1e-9, "same length")
        assertTrim(revert(map, start: 0.02, end: 20), 10.02, 30, .kept)
        // a bake that also cut the end: the unmoved end is the bake's last moment
        let both = try bake([(10, 35, 1)])
        assertTrim(revert(both, start: 3), 13, 35, .kept)
    }

    /// Two saves stacked: 10 s cut, saved; 5 s more cut on the baked video, saved again (the map
    /// is composed: the second baked video starts at second 15). A 2…8 trim on it is 17…23.
    func testATrimOnAStackedBakeGoesBackThroughBothSaves() throws {
        let first = try bake([(10, nil, 1)])
        let again = TimelineClip(sessionMediaID: nil, localIdentifier: "A", isPhoto: false, order: 0,
                                 trimStart: 5)
        let stacked = try XCTUnwrap(ClipBakePlan.timeMap(parts: [again], sourceDurations: [again.id: 30],
                                                         transitions: [], existing: first))
        XCTAssertEqual(stacked.segments, [segment(0, 15)])
        XCTAssertEqual(stacked.renditionDurationSec, 25, accuracy: 1e-9)
        assertTrim(revert(stacked, start: 2, end: 8), 17, 23, .kept)
        assertTrim(revert(stacked, start: 0, end: 8), 15, 23, .kept)
        assertTrim(revert(stacked, start: 0), 0, nil, .whole)
    }

    // MARK: Edges

    func testTrimsAtAndPastTheEdges() throws {
        let map = try bake([(10, 35, 1)])      // a 25 s video of 10…35
        // with the start moved, an end at the baked video's end is its last moment (35)
        assertTrim(revert(map, start: 3, end: 25), 13, 35, .kept)
        assertTrim(revert(map, start: 3), 13, 35, .kept)
        // an end stored past the baked video's end reads as its end
        assertTrim(revert(map, start: 3, end: 31), 13, 35, .kept)
        // an end just inside it keeps its moment (34.5 of the 40 s recording)
        assertTrim(revert(map, start: 3, end: 24.5), 13, 34.5, .kept)
        // a start at or past the baked video's end keeps nothing: cleared, with the note
        assertTrim(revert(map, start: 25), 0, nil, .cleared)
        assertTrim(revert(map, start: 30, end: 31), 0, nil, .cleared)
        // the restored length is not known: the end keeps the moment it found
        assertTrim(revert(map, start: 3, end: 20, restoredLength: nil), 13, 30, .kept)
        assertTrim(revert(map, start: 3, restoredLength: nil), 13, 35, .kept)
        // a last moment at the restored video's end, read a few frames short, is "to the end"
        assertTrim(revert(try bake([(10, nil, 1)]), start: 3, restoredLength: 39.97), 13, nil, .kept)
        // a restored video shorter than the moment: cleared
        assertTrim(revert(map, start: 20, restoredLength: 25), 0, nil, .cleared)
    }

    // MARK: Back to a replaced video

    /// "Replace original" at 2× made a 20 s video (recording 0…40); a "Save to original" over it
    /// cut its first 2 s (recording 4…40 at 2×). Reverting goes back to the replaced video, which
    /// still plays at 2×: a trim of 1…3 on the saved video (recording 6…10) is 3…5 of it.
    func testATrimGoesBackToTheReplacedVideoThroughItsMap() throws {
        let replaced = BakedTimeMap(segments: [segment(0, 0, 2)], renditionDurationSec: 20, isRevertible: false)
        let saved = BakedTimeMap(segments: [segment(0, 4, 2)], renditionDurationSec: 18, isRevertible: true,
                                 revertsTo: replaced.timing)
        XCTAssertEqual(ClipBakePlan.revertFinding(map: saved), .backToReplaced(replaced))
        assertTrim(revert(saved, start: 1, end: 3, restored: replaced, restoredLength: 20), 3, 5, .kept)
        assertTrim(revert(saved, start: 0, restored: replaced, restoredLength: 20), 0, nil, .whole)
    }

    /// A moment the replaced video does not hold (the replace cut it) clears the trim.
    func testAMomentTheReplacedVideoCutOutClearsTheTrim() throws {
        // the replaced video holds 0…10 and 20…40 of the recording
        let replaced = BakedTimeMap(segments: [segment(0, 0), segment(10, 20)], renditionDurationSec: 30,
                                    isRevertible: false)
        // a later "Save to original" at 1× of… a map that reads 12…15 of the recording at its start
        // (as a hand-made map: the bake itself never reads outside the replaced video)
        let saved = BakedTimeMap(segments: [segment(0, 12)], renditionDurationSec: 3, isRevertible: true,
                                 revertsTo: replaced.timing)
        assertTrim(revert(saved, start: 1, restored: replaced, restoredLength: 30), 0, nil, .cleared)
    }

    // MARK: Source time → rendition time

    func testRenditionTimeOfASourceMoment() {
        let map = BakedTimeMap(segments: [segment(0, 0), segment(10, 20, 2)], renditionDurationSec: 20)
        XCTAssertEqual(map.renditionTime(sourceTime: 5), 5)
        XCTAssertNil(map.renditionTime(sourceTime: 15), "left out between the parts")
        XCTAssertEqual(map.renditionTime(sourceTime: 20), 10, "a start at the join is the second part")
        XCTAssertEqual(map.renditionTime(sourceTime: 10, asEnd: true), 10, "an end at the join is the first part")
        XCTAssertNil(map.renditionTime(sourceTime: 10), "a start where the first part ends is not in it")
        XCTAssertEqual(map.renditionTime(sourceTime: 30), 15)
        XCTAssertEqual(map.renditionTime(sourceTime: 80), 40, "the last segment runs on")
        let shifted = BakedTimeMap(segments: [segment(0, 10)], renditionDurationSec: 30)
        XCTAssertNil(shifted.renditionTime(sourceTime: 4), "before the first kept frame")
    }

    // MARK: The project

    /// Only the reverted video's clips change, and only their trims. Overlays keep their stored
    /// times. Part 1 starts at the baked start (trim 0) with its end moved; part 2 has its start
    /// moved. On a plain start-trim bake both keep their lengths, the slots are unchanged, and a
    /// text that starts before the clip and ends inside it is over the same moments as before.
    func testTheProjectAfterARevert() throws {
        let mediaA = UUID(), mediaB = UUID()
        let map = try bake([(10, nil, 1)])
        let a1 = TimelineClip(sessionMediaID: mediaA, localIdentifier: "A", isPhoto: false, order: 1,
                              trimStart: 0, trimEnd: 12)
        let a2 = TimelineClip(sessionMediaID: mediaA, localIdentifier: "A", isPhoto: false, order: 2,
                              trimStart: 12, speed: 1.5)
        let b = TimelineClip(sessionMediaID: mediaB, localIdentifier: "B", isPhoto: false, order: 0,
                             trimStart: 2, trimEnd: 6)
        var withLead = a1
        withLead.hrLeadSec = 8
        let text = OverlayItem(kind: .text, content: "Send", startSec: 3, endSec: 6)        // over B and A
        let tag = OverlayItem(kind: .climbName, content: "Crimp", startSec: 4, endSec: 11, clipID: a1.id)
        let s = StudioProjectSnapshot(title: "T", aspectRaw: "portrait9x16", backgroundRaw: "black",
                                      clips: [b, withLead, a2],
                                      transitions: [StudioTransition(afterClipID: b.id)],
                                      overlays: [text, tag], audioTracks: [])
        let row = ClipBakePlan.RevertedRow(mediaID: mediaA, localIdentifier: "A", bakedMap: map,
                                           bakedLengthSec: 30, restored: nil, restoredLengthSec: 40)
        let out = ClipBakePlan.revertingTrims(s, rows: [row])
        XCTAssertTrue(out.noted.isEmpty)
        let clips = Dictionary(uniqueKeysWithValues: out.snapshot.clips.map { ($0.id, $0) })
        XCTAssertEqual(clips[b.id], b, "another video's clip is not touched")
        XCTAssertEqual(clips[a1.id]?.trimStart, 10, "a part starting at the baked start keeps second 10")
        XCTAssertEqual(clips[a1.id]?.trimEnd, 22)
        XCTAssertEqual(clips[a1.id]?.hrLeadSec, 8, "the HR window stays")
        XCTAssertEqual(clips[a2.id]?.trimStart, 22)
        XCTAssertNil(clips[a2.id]?.trimEnd)
        XCTAssertEqual(clips[a2.id]?.speed, 1.5, "the speed set after the bake stays")
        XCTAssertEqual(out.snapshot.overlays, s.overlays, "overlays keep their stored times")
        XCTAssertEqual(out.snapshot.transitions, s.transitions)

        // the slots are the same before (on the 30 s baked video) and after (on the 40 s recording)
        func slots(_ snap: StudioProjectSnapshot, _ lengthA: Double) -> [Double] {
            StudioGeometry.timeline(clips: snap.clips,
                                    sourceDurations: [b.id: 10, a1.id: lengthA, a2.id: lengthA],
                                    transitions: snap.transitions).flatMap { [$0.startSec, $0.endSec] }
        }
        XCTAssertEqual(slots(s, 30), slots(out.snapshot, 40))
        // and the frame under the text's end (inside part 1) is the same moment of the recording
        let slot = try XCTUnwrap(StudioGeometry.timeline(clips: s.clips, sourceDurations: [b.id: 10, a1.id: 30, a2.id: 30],
                                                         transitions: s.transitions).first { $0.clip.id == a1.id })
        let intoClip = text.endSec - slot.startSec
        XCTAssertGreaterThan(intoClip, 0, "the text ends inside part 1")
        XCTAssertEqual(ClipCaptureClock(offsetSec: 60, timeMap: map).captureTime(renditionTime: intoClip),
                       ClipCaptureClock(offsetSec: 60).captureTime(renditionTime: 10 + intoClip), accuracy: 1e-9)

        // a trim the revert cannot keep is cleared and noted
        let gone = ClipBakePlan.RevertedRow(mediaID: mediaA, localIdentifier: "A", bakedMap: map,
                                            bakedLengthSec: 30, restored: nil, restoredLengthSec: 12)
        let cleared = ClipBakePlan.revertingTrims(s, rows: [gone])
        XCTAssertEqual(cleared.noted, [a1.id, a2.id])
        XCTAssertEqual(cleared.snapshot.clips.first { $0.id == a2.id }?.trimStart, 0)
    }
}
