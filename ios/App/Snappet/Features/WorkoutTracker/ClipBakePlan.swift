import Foundation

/// **Pure** decisions behind the Studio's bake lane (prompt 117 — "Save to original"): which projects
/// can bake, and how a DESTRUCTIVE bake re-points the app's records at the replacement asset. The
/// device-only Photos writes live in `ClipBakeService`; everything here runs in `SnappetTests`.
enum ClipBakePlan {

    /// The single source asset a bake writes into, or `nil` when baking isn't offered. A bake renders
    /// the COMPOSITION into ONE Photos asset, so it's only meaningful when:
    /// - the visible timeline is **video-only** (a photo segment has no "original" to bake into) and
    ///   every clip references the same source (the "Edit this clip" scoped studio, or split parts);
    /// - the scope COVERS the asset: every clip of that asset in the FULL project is visible — a
    ///   scoped studio hiding another part of the same asset would render, re-point, and offset-shift
    ///   against footage the render doesn't contain.
    /// A multi-asset (or partially-scoped) composition exports as a new video instead.
    static func bakeTarget(visible: [TimelineClip], all: [TimelineClip]) -> String? {
        guard !visible.isEmpty, visible.allSatisfy({ !$0.isPhoto }) else { return nil }
        let ids = Set(visible.map(\.localIdentifier))
        guard ids.count == 1, let target = ids.first else { return nil }
        let visibleIDs = Set(visible.map(\.id))
        let allParts = all.filter { !$0.isPhoto && $0.localIdentifier == target }
        guard allParts.allSatisfy({ visibleIDs.contains($0.id) }) else { return nil }
        return target
    }

    /// Neutralize the edit state a bake just burned INTO the pixels, for the target asset's parts:
    /// trims (the rendition/replacement plays the kept range), speed, filter + manual adjust, crop,
    /// Ken-Burns keyframes, and volume. Without this, reopening the project would re-apply every edit
    /// ON TOP of the baked pixels (double speed, double filter, re-trimmed rendition) — the composer
    /// resolves the asset's CURRENT (baked) version. Both bake variants use it: after a bake, "the
    /// asset IS the edit" (flattening semantics; a Photos revert restores pixels, not project edits).
    /// The clip's `baked` record is not edit state and is left alone.
    static func neutralizedClips(_ clips: [TimelineClip], localIdentifier: String) -> [TimelineClip] {
        clips.map { clip in
            guard !clip.isPhoto, clip.localIdentifier == localIdentifier else { return clip }
            var c = clip
            c.trimStart = 0
            c.trimEnd = nil
            c.speed = 1
            c.filter = .none
            c.filterIntensity = 1
            c.adjust = nil
            c.cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
            c.scaleKeyframes = []
            c.volume = nil
            return c
        }
    }

    // MARK: What a bake writes on the `SessionMedia` rows (prompts 117, 303, 305)

    /// The row values a bake writes. `timeMap` is always written, also when it is `nil`.
    struct MediaUpdate: Equatable, Sendable {
        var offsetSec: Double
        var durationSec: Double?
        var timeMap: BakedTimeMap?
    }

    /// How the video a bake renders maps back to the ORIGINAL recording (prompt 305), or `nil`
    /// when it is that recording second for second (nothing trimmed at the start, speed 1, no
    /// footage left out between parts). Whether a `nil` is stored as `nil` or as an identity
    /// record is decided by `revertibleMediaUpdate` / `replacedMediaUpdate`, not here.
    ///
    /// `parts` are the clips the bake rendered (the same snapshot the render was made from), with
    /// the source lengths and transitions the composer was given. Each part becomes one segment
    /// over the stretch of the output it OWNS (`StudioGeometry.ownedWindows`):
    /// - a start trim sets the segment's source start; a speed change sets its speed;
    /// - two split parts give two segments, and the footage left out between them is the jump in
    ///   source time from one to the next;
    /// - a transition between two parts shows both for its length. It is split at its middle, the
    ///   rule the HR tile and the playhead already use: the outgoing part gives the times for the
    ///   first half, the incoming part for the second. A part that owns nothing has no segment.
    ///
    /// `existing` is the map the asset already carries: the bake rendered the asset's CURRENT
    /// video, so the parts' trims are times in the earlier rendition. The result is the two maps
    /// composed (a second 2× on top of a first 2× is 4×; a second start trim is found through the
    /// first map), still measured from the original recording.
    static func timeMap(parts: [TimelineClip], sourceDurations: [UUID: Double],
                        transitions: [StudioTransition], existing: BakedTimeMap? = nil,
                        isRevertible: Bool = true) -> BakedTimeMap? {
        let placed = StudioGeometry.timeline(clips: parts.filter { !$0.isPhoto },
                                             sourceDurations: sourceDurations, transitions: transitions)
        let owned = StudioGeometry.ownedWindows(placed)
        var segments: [BakedTimeMap.Segment] = []
        var total = 0.0
        for (p, w) in zip(placed, owned) where w.end - w.start > BakedTimeMap.tolerance {
            let speed = StudioGeometry.clampSpeed(p.clip.speed)
            // Where this stretch starts in the video that was rendered FROM.
            let assetStart = max(0, p.clip.trimStart) + (w.start - p.startSec) * speed
            let assetEnd = assetStart + (w.end - w.start) * speed
            total = max(total, w.end)
            guard let existing else {
                segments.append(.init(renditionStartSec: w.start, sourceStartSec: assetStart, speed: speed))
                continue
            }
            for piece in existing.sourcePieces(from: assetStart, to: assetEnd) {
                segments.append(.init(renditionStartSec: w.start + (piece.renditionStart - assetStart) / speed,
                                      sourceStartSec: piece.sourceStart,
                                      speed: speed * piece.speed))
            }
        }
        guard !segments.isEmpty else {
            return existing.flatMap {
                $0.isIdentity ? nil : BakedTimeMap(segments: $0.segments,
                                                   renditionDurationSec: $0.renditionDurationSec,
                                                   isRevertible: isRevertible)
            }
        }
        let map = BakedTimeMap(segments: segments, renditionDurationSec: total,
                               isRevertible: isRevertible).joiningContinuousSegments()
        return map.isIdentity ? nil : map
    }

    /// The `SessionMedia` field updates a destructive bake applies in the plain case: the
    /// replacement asset IS the rendered composition, so its capture offset moves to where the
    /// kept footage started (`oldOffset + earliest kept source time`) and its duration becomes the
    /// rendered length. `replacedMediaUpdate` is what the bake calls; it uses this for the offset.
    static func mediaUpdate(oldOffsetSec: Double, earliestTrimStart: Double,
                            renderedDurationSec: Double?) -> (offsetSec: Double, durationSec: Double?) {
        (max(0, oldOffsetSec + max(0, earliestTrimStart)), renderedDurationSec)
    }

    /// What "Replace original" writes (prompt 305). `timeMap` is `ClipBakePlan.timeMap` for the
    /// bake, measured from the recording the old offset describes.
    ///
    /// The offset moves forward to the earliest footage the new video holds, as it always did,
    /// and that shift is taken out of the map (`movingSource`), so one shift is never in both.
    ///
    /// A map is ALWAYS stored, marked not revertible: it is the row's record that this asset IS
    /// the bake. The new asset has no edited rendition, which is exactly what the revert probe
    /// looks for, so without the record the next Studio open took the clip for reverted and
    /// cleared `isBaked`. For a plain start trim (or no timing change) the stored map is the
    /// identity over the rendered length; it changes no time.
    static func replacedMediaUpdate(oldOffsetSec: Double, renderedDurationSec: Double?,
                                    timeMap: BakedTimeMap?) -> MediaUpdate {
        let shift = max(0, timeMap?.earliestSourceSec ?? 0)
        let moved = mediaUpdate(oldOffsetSec: oldOffsetSec, earliestTrimStart: shift,
                                renderedDurationSec: renderedDurationSec)
        let rendered = renderedDurationSec.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        var kept = timeMap?.movingSource(earlierBy: shift)
            ?? .identity(durationSec: rendered ?? 0, isRevertible: false)
        kept.isRevertible = false
        kept.revertsTo = nil            // the old asset, and whatever it could revert to, is gone
        return MediaUpdate(offsetSec: moved.offsetSec, durationSec: moved.durationSec, timeMap: kept)
    }

    /// The `SessionMedia` field updates a "Save to original" bake applies (prompts 303, 305). The
    /// length becomes the rendered length: it is what the asset now plays, and it is the
    /// timeline's fallback when the video is later not on this phone. The capture offset does
    /// NOT move, unlike `mediaUpdate`: the asset still holds the original video, "Revert to
    /// Original" in Photos brings it back, and the offset from before the bake is the only
    /// record of when that original starts. What the bake did to the timing is `timeMap`
    /// (`ClipBakePlan.timeMap`), stored beside the offset. A rendered length that could not be
    /// read keeps the recorded one.
    ///
    /// `existing` is the map the row carried before this bake. When the asset under the bake is
    /// a replaced video (`existing.revertBase`), a Photos revert goes back to THAT video, not to
    /// the recording: its timing is kept inside the new map as `revertsTo`, and the new map is
    /// stored even when it is the identity. Otherwise a bake that changes no timing stores `nil`.
    static func revertibleMediaUpdate(oldOffsetSec: Double, oldDurationSec: Double?,
                                      renderedDurationSec: Double?,
                                      timeMap: BakedTimeMap? = nil,
                                      existing: BakedTimeMap? = nil) -> MediaUpdate {
        let rendered = renderedDurationSec.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let length = rendered ?? oldDurationSec
        var kept = timeMap
        if let base = existing?.revertBase {
            kept = kept ?? .identity(durationSec: length ?? 0, isRevertible: true)
            kept?.revertsTo = base
        } else {
            kept?.revertsTo = nil
        }
        kept?.isRevertible = true
        return MediaUpdate(offsetSec: oldOffsetSec, durationSec: length, timeMap: kept)
    }

    /// The recorded length after "Revert to Original" was found: the asset's own length (the
    /// original video is back), or the recorded one when the asset's could not be read.
    static func revertedDuration(recorded: Double?, asset: Double?) -> Double? {
        asset.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? recorded
    }

    /// What the revert probe's "this asset has no edited rendition" means for a baked row
    /// (prompt 305).
    enum RevertFinding: Equatable, Sendable {
        /// The asset IS the bake ("Replace original"): nothing was reverted, nothing changes.
        case nothingToRevert
        /// A "Save to original" over a replaced video was reverted: the asset plays the replaced
        /// video again. The row stays baked, with that video's map and length.
        case backToReplaced(BakedTimeMap)
        /// The asset plays the recording again: the flag, the map and the clip's `baked` record go.
        case backToRecording
    }

    /// Read a baked row's map as the answer to "no edited rendition was found". A row with no
    /// map (a "Save to original" that changed no timing, or any clip baked before prompt 305,
    /// replaced ones included) is `backToRecording`, as it always was.
    static func revertFinding(map: BakedTimeMap?) -> RevertFinding {
        guard let map else { return .backToRecording }
        guard map.isRevertible else { return .nothingToRevert }
        return map.revertedMap.map(RevertFinding.backToReplaced) ?? .backToRecording
    }

    // MARK: The trim after a revert (prompt 326)

    /// A clip's kept range after its "Save to original" was reverted in Photos.
    struct RevertedTrim: Equatable, Sendable {
        enum Fit: Equatable, Sendable {
            /// The clip was not trimmed after its bake (neither edge moved), so it keeps the whole
            /// restored video: the revert undoes what the bake cut, as it always did.
            case whole
            /// Both edges are at the same moments of the recording as before the revert.
            case kept
            /// An edge is a moment the restored video does not hold: the whole video is kept.
            case cleared
        }
        var trimStart: Double
        var trimEnd: Double?
        var fit: Fit
        /// The user's own trim could not be kept: the Studio says so.
        var needsNote: Bool { fit == .cleared }
    }

    /// The shortest kept range a revert leaves (a shorter one is `cleared`).
    static let minRevertedKeptSec = 0.1

    /// Where a clip's kept range goes when the video it was trimmed on is reverted in Photos.
    ///
    /// The trim was set on the BAKED video: `trimStart`/`trimEnd` are seconds of it (`trimEnd`
    /// `nil` = to its end), and `bakedMap` says which second of the recording each of its
    /// seconds shows. The baked video's length is the map's planned length (`bakedLengthSec`,
    /// the length read after the render, only when the map has none). Photos brings back the
    /// recording (`restored` `nil`) or a replaced video with its own map (`backToReplaced`);
    /// `restoredLengthSec` is its length when Photos gave it.
    ///
    /// The rule:
    /// - **Neither edge moved** (trim 0, to the end): the whole restored video (`whole`). The
    ///   revert is how the user undoes the bake, so what the bake cut comes back, as it did
    ///   before this rule.
    /// - **Either edge moved**: BOTH edges stay at the same moments. Each is read through
    ///   `bakedMap` (the range's first frame and its last; an edge at the baked video's start
    ///   is its first moment, one at its end its last) and found again in the restored video.
    ///   A start trim of 5 s on a video baked with the first 10 s cut is 15 s into the
    ///   recording; an end trim alone keeps the start at second 10. For a plain start-trim bake
    ///   the clip's length and slot do not change.
    /// - The bake's speed is not kept (the restored video plays at its own rate) and footage the
    ///   bake left out between the two edges comes back: both are the bake, undone. After a
    ///   revert of a sped-up or a joined bake the clip is therefore longer or shorter, and
    ///   overlays at fixed output times are over other moments (by design; see decisions.md).
    /// - An edge whose moment the restored video does not hold (cut from a replaced video, or
    ///   past the end of a restored video shorter than recorded), or edges less than
    ///   `minRevertedKeptSec` apart, clear the trim: `cleared`, and the Studio tells the user.
    static func trimAfterRevert(trimStart: Double, trimEnd: Double?, bakedMap: BakedTimeMap,
                                bakedLengthSec: Double?, restored: BakedTimeMap? = nil,
                                restoredLengthSec: Double?) -> RevertedTrim {
        let edge = 0.01
        let endSlack = 0.05      // a restored length read a few frames short is still "the end"
        let planned = bakedMap.renditionDurationSec
        let oldLength = planned > 0 ? planned
            : (bakedLengthSec.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0)
        let newLength = restoredLengthSec.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let a = max(0, trimStart)
        let b = min(trimEnd ?? oldLength, oldLength)
        let movedStart = a > edge
        let movedEnd = trimEnd != nil && b < oldLength - edge
        let cleared = RevertedTrim(trimStart: 0, trimEnd: nil, fit: .cleared)
        guard movedStart || movedEnd else { return RevertedTrim(trimStart: 0, trimEnd: nil, fit: .whole) }
        guard b - a > BakedTimeMap.tolerance else { return cleared }
        let target = restored ?? .identity(durationSec: newLength ?? oldLength, isRevertible: true)
        // The moments at the two edges: the first frame the range plays and the last.
        let pieces = bakedMap.sourcePieces(from: a, to: b)
        guard let first = pieces.first, let last = pieces.last,
              var start = target.renditionTime(sourceTime: first.sourceStart),
              let foundEnd = target.renditionTime(sourceTime: last.sourceEnd, asEnd: true)
        else { return cleared }
        var end: Double? = foundEnd
        if let n = newLength {
            guard start < n - edge, foundEnd <= n + endSlack else { return cleared }
            if foundEnd >= n - endSlack { end = nil }
        }   // an unknown restored length keeps the end moment it found
        if start <= edge { start = 0 }
        guard (end ?? newLength ?? foundEnd) - start >= minRevertedKeptSec else { return cleared }
        return RevertedTrim(trimStart: start, trimEnd: end, fit: .kept)
    }

    /// One row a revert check found reverted, as the trim mapping needs it: the map and length it
    /// had while the clip was edited, and what Photos brought back.
    struct RevertedRow: Equatable, Sendable {
        var mediaID: UUID
        var localIdentifier: String
        var bakedMap: BakedTimeMap
        var bakedLengthSec: Double?
        /// `nil` = the recording (`backToRecording`); else the replaced video's map.
        var restored: BakedTimeMap?
        var restoredLengthSec: Double?
    }

    /// The project after a revert, with every part of a reverted video trimmed through
    /// `trimAfterRevert`. Only the trims change:
    /// - the clip's own speed (set after the bake), the transitions and the HR window (seconds
    ///   before the first kept frame and after the last, not positions) stay;
    /// - a climb tag bound to the clip follows its slot, as after any trim;
    /// - text, stickers and picture-in-picture keep their stored output times, as after any trim
    ///   (prompt 297). For a clip with a moved edge (`kept`) whose range the bake played at the
    ///   restored video's rate with nothing cut inside it (a plain start-trim bake), the clip's
    ///   length and slot are unchanged and each overlay is over the same moment as before.
    ///   Otherwise the clip's length changes and they are over other moments, by design: an
    ///   untrimmed clip gets back what the bake cut (`whole`), a sped-up range plays at the
    ///   recording's rate, and footage cut between the edges is back.
    /// `noted` holds the clips whose trim was cleared.
    static func revertingTrims(_ s: StudioProjectSnapshot, rows: [RevertedRow])
        -> (snapshot: StudioProjectSnapshot, noted: Set<UUID>) {
        var out = s
        var noted: Set<UUID> = []
        for i in out.clips.indices where !out.clips[i].isPhoto {
            let c = out.clips[i]
            guard let row = rows.first(where: { row in
                c.sessionMediaID.map { $0 == row.mediaID } ?? (c.localIdentifier == row.localIdentifier)
            }) else { continue }
            let t = trimAfterRevert(trimStart: c.trimStart, trimEnd: c.trimEnd, bakedMap: row.bakedMap,
                                    bakedLengthSec: row.bakedLengthSec, restored: row.restored,
                                    restoredLengthSec: row.restoredLengthSec)
            out.clips[i].trimStart = t.trimStart
            out.clips[i].trimEnd = t.trimEnd
            if t.needsNote { noted.insert(c.id) }
        }
        return (out, noted)
    }

    /// Re-point a project's timeline at the replacement asset (destructive bake): neutralize the
    /// baked edit state (`neutralizedClips`) AND swap the `localIdentifier` on the old asset's parts.
    static func repointedClips(_ clips: [TimelineClip], from oldID: String, to newID: String) -> [TimelineClip] {
        neutralizedClips(clips, localIdentifier: oldID).map { clip in
            guard clip.localIdentifier == oldID else { return clip }
            var c = clip
            c.localIdentifier = newID
            return c
        }
    }

    // MARK: Flatten (prompt 294 — what leaves the project after a bake)

    /// True when the bake renders the WHOLE project: every clip is a video part of `target`. False
    /// for the "Edit this clip" scoped studio of a session with other clips — the common case, since
    /// one project is shared by the whole session.
    static func coversWholeProject(_ s: StudioProjectSnapshot, target: String) -> Bool {
        !s.clips.isEmpty && s.clips.allSatisfy { !$0.isPhoto && $0.localIdentifier == target }
    }

    /// The project after a bake of `target`, computed from the snapshot the render was made from.
    /// The rule is "remove exactly what is now in the pixels, and nothing that belongs to another
    /// clip":
    /// - The target's parts become ONE neutral clip in the first part's place (two split parts left
    ///   as two clips would each play the whole baked video). `replacedBy` re-points it at the new
    ///   asset after "Replace original".
    /// - Overlays bound to a target part are removed. Overlays bound to other clips are kept.
    /// - A transition after any part but the last was between two parts, so it is removed. A
    ///   transition after the last part leads to another clip, so it moves to the merged clip.
    /// - When the bake covers the whole project, everything project-wide was rendered too and is
    ///   removed: unbound text/stickers/climb tags, picture-in-picture, the HR tile, the base frame,
    ///   and the added music (the composer mixes it into every render — prompt 300).
    /// - When other clips exist, project-wide items are KEPT, because the other clips still use
    ///   them. A picture-in-picture that showed the replaced asset is re-pointed at the new one.
    ///   The merged clip gets a `baked` record of the kept items that are in its pixels (prompt
    ///   295), so the Studio does not draw them over it again. It is added to the record the parts
    ///   already had, and items no longer in the project are dropped from it.
    ///
    /// `hrTileDrawn` is false when the render had no HR tile to draw although the project has one
    /// (no heart-rate data for the clip); the record then does not claim the tile.
    static func flattened(_ s: StudioProjectSnapshot, target: String,
                          replacedBy newID: String? = nil,
                          hrTileDrawn: Bool = true) -> StudioProjectSnapshot {
        let ordered = StudioGeometry.ordered(s.clips)
        let parts = ordered.filter { !$0.isPhoto && $0.localIdentifier == target }
        guard let first = parts.first, let last = parts.last else { return s }
        let whole = coversWholeProject(s, target: target)
        let partIDs = Set(parts.map(\.id))
        // What the bake rendered: the parts, their overlays and the unbound ones, minus what an
        // earlier bake already put in the pixels.
        var scope = s
        scope.clips = parts
        scope.overlays = s.overlays.filter { $0.clipID.map(partIDs.contains) ?? true }
        let rendered = standingDown(scope, visible: parts)
        var out = s

        // Clips: one neutral clip in the first part's place.
        var merged = neutralizedClips([first], localIdentifier: target)[0]
        if let newID { merged.localIdentifier = newID }
        out.clips = ordered.filter { !partIDs.contains($0.id) || $0.id == first.id }
            .map { $0.id == first.id ? merged : $0 }
            .enumerated().map { i, c in var c = c; c.order = i; return c }

        // Transitions: those between parts are in the pixels; the one leaving the last part stays.
        out.transitions = s.transitions.compactMap { t in
            guard partIDs.contains(t.afterClipID) else { return t }
            guard !whole, t.afterClipID == last.id else { return nil }
            var t = t
            t.afterClipID = first.id
            return t
        }

        if whole {
            out.overlays = []
            out.hrOverlay = nil
            out.baseFrame = nil
            out.audioTracks.removeAll { $0.kind != .original }
        } else {
            out.overlays = s.overlays.compactMap { ov in
                if let clipID = ov.clipID, partIDs.contains(clipID) { return nil }
                guard let newID, ov.kind == .video, ov.content == target else { return ov }
                var ov = ov
                ov.content = newID
                return ov
            }
        }

        // The record (prompt 295). After a whole-project bake nothing project-wide is left, so
        // every part of it is pruned and it ends up `nil`.
        var record = parts.compactMap(\.baked).reduce(BakedItems()) { $0.union($1) }
        var overlayIDs = Set(record.overlayIDs)
        overlayIDs.formUnion(rendered.overlays
            .filter { $0.clipID == nil && ($0.kind == .video || !$0.content.isEmpty) }.map(\.id))
        var trackIDs = Set(record.audioTrackIDs)
        trackIDs.formUnion(rendered.audioTracks.filter { $0.kind != .original }.map(\.id))
        record.overlayIDs = BakedItems.sorted(overlayIDs.intersection(out.overlays.map(\.id)))
        record.audioTrackIDs = BakedItems.sorted(trackIDs.intersection(out.audioTracks.map(\.id)))
        record.hrTile = (record.hrTile || (hrTileDrawn && rendered.hrOverlay?.tile != nil))
            && out.hrOverlay != nil
        record.baseFrame = (record.baseFrame || rendered.baseFrame != nil) && out.baseFrame != nil
        if let i = out.clips.firstIndex(where: { $0.id == first.id }) {
            out.clips[i].baked = record.isEmpty ? nil : record
        }
        return out
    }

    // MARK: Stand-down (prompt 295 — what the Studio must not draw over a baked clip)

    /// The items that are in the pixels of EVERY visible clip. Empty when the timeline is empty or
    /// any visible clip has no record (never baked, baked before prompt 295, or a photo).
    static func bakedInEveryClip(_ visible: [TimelineClip]) -> BakedItems {
        guard let first = visible.first else { return BakedItems() }
        return visible.dropFirst().reduce(first.baked ?? BakedItems()) {
            $0.intersection($1.baked ?? BakedItems())
        }
    }

    /// The snapshot the Studio previews and renders. Nothing is stored: the project keeps every
    /// item for the clips that do not have it in their pixels.
    ///
    /// Project-wide items (overlays with no clip, added music, the HR tile, the base frame) span
    /// the whole output, so one is dropped only when every visible clip's `baked` record holds it.
    /// That is the "Edit this clip" scope of a baked clip. An item added after the bake is in no
    /// record and is kept. On a mixed timeline nothing is dropped here (the composer has no
    /// per-clip gate for these items); the HR tile is held back per clip by `hidesHRTile`.
    static func standingDown(_ s: StudioProjectSnapshot, visible: [TimelineClip]) -> StudioProjectSnapshot {
        let baked = bakedInEveryClip(visible)
        guard !baked.isEmpty else { return s }
        var out = s
        let overlayIDs = Set(baked.overlayIDs), trackIDs = Set(baked.audioTrackIDs)
        out.overlays.removeAll { $0.clipID == nil && overlayIDs.contains($0.id) }
        out.audioTracks.removeAll { $0.kind != .original && trackIDs.contains($0.id) }
        if baked.hrTile { out.hrOverlay = nil }
        if baked.baseFrame { out.baseFrame = nil }
        return out
    }

    /// True when the HR tile must not draw over this clip: its pixels have one.
    static func hidesHRTile(over clip: TimelineClip?) -> Bool { clip?.baked?.hrTile ?? false }

    /// The session-wide HR tile (the fallback for clips with no capture offset) is one layer over
    /// the whole output, so it cannot skip a clip. It is allowed only when no visible clip has a
    /// tile in its pixels.
    static func allowsSessionWideTile(visible: [TimelineClip]) -> Bool {
        !visible.contains { hidesHRTile(over: $0) }
    }

    /// The project after Photos reverted these assets to their originals: the pixels no longer
    /// carry anything, so the clips' records go and the project's items draw again.
    static func clearingBakeRecords(_ s: StudioProjectSnapshot, mediaIDs: Set<UUID>,
                                    localIdentifiers: Set<String>) -> StudioProjectSnapshot {
        var out = s
        for i in out.clips.indices where out.clips[i].baked != nil {
            let c = out.clips[i]
            if (c.sessionMediaID.map(mediaIDs.contains) ?? false) || localIdentifiers.contains(c.localIdentifier) {
                out.clips[i].baked = nil
            }
        }
        return out
    }
}
