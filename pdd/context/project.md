# Project: Snappet Mobile (iOS)

**Last updated**: 2026-06-11
**Type**: Native iOS app (Swift / SwiftUI) — the native companion to the [Snappet web hub](https://github.com/harshal2802/Snappet).

## What we're building

A native iOS app whose flagship feature is **workout-tracking + HR-driven auto-highlight reels**:
the user does a normal Apple Watch workout and films however they like; Snappet reads the workout's
**heart-rate series from HealthKit**, **auto-finds the photos/videos shot during the workout window**,
and **assembles a highlight reel ranked by HR intensity** — minimal manual work by default, full
control for power users.

It is also the proof of the broader **Snappet daily-app-suite** thesis: mini-apps sharing one
on-device data layer ("Snappet Core") that compounds into a unified daily home.

## Who it's for

People who already track workouts on an Apple Watch and want shareable highlight reels without manual
video editing — climbers, runners, dancers first. Casual users get a finished reel in one tap; power
users curate it.

## The product brain lives in the web repo

This repo is **code + prompt assets**. The authoritative product thinking lives in
[harshal2802/Snappet](https://github.com/harshal2802/Snappet):

| What | Where (web repo) |
|---|---|
| Deep research (feasibility + UX), the source of truth for every design claim | GitHub issue [#60](https://github.com/harshal2802/Snappet/issues/60) |
| Initiative plan & full prompt chain | `pdd/prompts/features/native-mobile/PLAN-snappet-mobile.md` |
| **Snappet Core** shared data-schema spec | `pdd/context/snappet-core-schema.md` |
| Separate-repo rationale | `pdd/context/decisions.md` (2026-05-30 entry) |

The schema is **copied/generated** per platform when implementation starts — it is not a runtime
import. When it changes, it changes in the web repo first. A local mirror of the parts the engine
already implements lives in [`snappet-core-schema.md`](./snappet-core-schema.md).

## Stack

- **Language**: Swift 6 (strict concurrency; `Sendable` enforced).
- **UI**: SwiftUI (`@Observable` / `@MainActor` view models, `NavigationStack`).
- **Algorithm core**: `HighlightEngine` — a pure-Swift SPM package with **zero platform dependencies**
  (no HealthKit/AVFoundation/UIKit). The swappable selection algorithm; unit-tested with XCTest.
- **Platform services**: HealthKit (completed-workout HR reads), Photos/PhotoKit (time-window media
  discovery), AVFoundation (`AVMutableComposition` + `AVAssetExportSession` on-device reel export).
- **Project generation**: XcodeGen (`ios/App/project.yml` → `Snappet.xcodeproj`); no `.pbxproj` churn in git.
- **Deployment target**: iOS 18.0. watchOS companion: later phase.
- **Experiments**: throwaway Python harnesses under `experiments/` (stdlib only, seeded/reproducible).

## What good output looks like

- The **default reel is genuinely good** — most users never open the editor (auto-generate-then-edit, #60 §B).
- **Progressive disclosure**: one-tap casual path; advanced controls behind "Edit".
- **Value-first, just-in-time permissions**; full Photo Library primed with a limited/multi-select fallback.
- The algorithm is **swappable + tunable in one place** (`AppModel.engine`, `HighlightConfig`) — no
  UI/pipeline change to switch HR-only → fusion.
- **Every edit produces training data** (the feedback loop) so the synthetic spike can become a
  data-driven GO. Using the app improves the app.
- Builds clean under Swift 6 strict concurrency; engine changes ship with passing unit tests.

## Constraints (what the AI should never do or suggest)

- **On-device only. No backend, no network sync, no accounts.** Health + media never leave the device.
  *(One explicit, **narrow** exception, added 2026-06-05 — keep it named so it can't be cited to justify
  general networking: the Kilter mini-app may make a **user-initiated** request to fetch the climb
  catalog onto the device, because that data is third-party-owned (Aurora) and can't legally be
  redistributed inside the app. No background sync, no analytics, no Snappet backend; health + media
  still never leave the device. See `decisions.md` (2026-06-05) and issue #42.)*
- **HealthKit/Photos are device-only** — they don't run in the simulator; don't claim a feature is
  "verified" off a type-check alone (see `decisions.md`).
- Keep `HighlightEngine` **platform-free** — no HealthKit/AVFoundation/UIKit imports in that target.
- **Don't hardwire HR-only.** The spike predicts the real winner is a fusion (HR + content + manual
  pins); keep the selector pluggable.
- No analytics/tracking/third-party SDKs. No feature creep beyond the flagship flow until it ships.
- Don't bump `HighlightConfig` knobs or selector weights from intuition — change them from replayed
  feedback data or a spike result, and record the why in `decisions.md`.

## Current state (2026-05-31)

🟡 **Clip vault (2026-11-19, P4 of Cloud Connect, prompt 269).** With Google set up, Cloud & Backup
has **Clip copies** → *Keep clip copies in Google Drive* (off by default): clips are copied to a
"Snappet Clips" folder and a clip no longer in Photos plays from there. **Find missing clips** gains
*Pick from Google Photos*: picks that match a missing clip are copied Google Photos → Drive without
using phone storage. **Folders (2026-11-20, prompt 270):** a *Folders* picker files the copies by
session (default), by activity then session, by month, or in one folder, named by capture date and
time; changing it moves the existing copies. Tested against a fake Google only; gaps listed in
`decisions.md`.

🟡 **Google Drive backup (2026-11-19, P3 of Cloud Connect, prompt 268).** *Back up to* gains **Google
Drive** with a *Sign in with Google* row — but only in a build that carries a Google client ID
(`GOOGLE_CLIENT_ID` in `ios/App/project.yml`, empty today; steps in `docs/google-cloud-setup.md`).
Backups go, encrypted, to a hidden app folder in the person's Drive. Tested against an in-memory
fake Google; nothing has run against real Google yet.

🟡 **Automatic cloud backup (2026-11-19, P2 of Cloud Connect, prompt 267).** Apps → **Cloud & Backup**
has an *Automatic backup* section: **Back up to** Off / iCloud (off by default), *Include heart-rate
samples* (off), *Wi-Fi only* (on), *Back up now*, and *Restore from a cloud backup…*. The backup
file is encrypted on the phone and kept in the person's iCloud (3 generations per device); an empty
install is offered the newest backup once ("Welcome back"). Simulator-verified against a local
folder vault; real iCloud transfer, second-phone restore and release signing are device-owed.

🟡 **Manual relink (2026-11-19, P1b of Cloud Connect, prompt 266).** Clips whose footage is gone
show as one row in Clips ("N clips aren’t on this phone") opening **Find missing clips**: the list
by session plus "Pick from this iPhone". Each pick is verified against the clip's fingerprint and
attached only on a unique match. Unit + simulator UI tests green; the real pick → attach round trip
is device-owed.

🟡 **Media link resilience (2026-11-19, `pdd/prompts/features/cloud-connect/`, P1 of Cloud Connect).**
Clips no longer depend on a single phone's PHAsset `localIdentifier`: `MediaLinkService` stamps a
cross-device `cloudIdentifier` + fingerprint on every `SessionMedia` while its asset resolves, and
re-links rows whose identifier died (deleted / freed-up asset, backup restored onto a new phone) via
the pure `MediaLinkPlanner`. The feed says "Not on this phone" for footage that is really gone, and
Studio opens iCloud-offloaded originals. Nothing leaves the phone. **Verified on a Mac
2026-11-19:** builds unchanged, `MediaLinkTests` 24/24, full unit suite green, an older backup still
restores, a pre-265 on-disk store migrates in place. **On the phone (MrRobot) 2026-11-19:** upgrade kept every row; 191 of
1,875 clips stamped with a cloud identifier + fingerprint, a second launch wrote nothing; the other
1,684 no longer resolve and found no match. "Not on this phone" confirmed by a read-only device test
(`MediaLinkDeviceUITests`). **Still owed, hands-on:** the duplicate re-link, Studio opening an offloaded original, restore on a second device. See the 2026-11-19 entry
in `decisions.md`. Later
phases: see `pdd/prompts/features/cloud-connect/PLAN.md`.

🟢 **Highlights convergence (2026-07-15, `pdd/prompts/features/highlights-convergence/`).** The
standalone **Workout Reels tile is RETIRED** — its list was made redundant by the watch→Clips import
and its export was the app's weakest video (never passed `hrOverlay:`). The reel maker converged
instead: ONE shared `ReelView` fed by `ReelSource` (`.kilterSession` / `.workoutSession` — the gym
detail's bespoke highlight sheet was deleted for SSOT / `.week`), exports burn the Studio glass HR
scorebug in a chosen format (Native/9:16/4:5/1:1, WYSIWYG preview), edit rows show PEAK-bpm badges,
and **Post to Clips** lands the reel as a ✦ REEL feed post (`SessionMedia.reelTitle`). New flagship
surface: the **Weekly Highlight Reel** — the week's sessions stitched onto one synthetic timeline →
a trimmed cross-session montage, offered as a Clips hero card + the App Library hero (the hero is
the wireframe's coral-gradient drop card as of P5). Home's fresh-install CTA now opens the Gym
Tracker. Fresh-install HealthKit read priming is the contextual **"Connect Apple Health" offer in
Clips** (P5 — the launch-reconcile request was tried and REVERTED; the offer's sheet fires only
from an explicit tap, gated on `ClipsHealthOffer` + a persisted asked/dismissed flag). Posted
reels are OUTPUT, not footage: excluded from Studio timeline seeds and badged ✦ REEL in the
session detail's media list (P5).

🟢 **Now the Snappet daily-app SUITE (P9) — builds + runs on the iOS simulator.** A `TabView` shell
(Home dashboard + App Library) over an on-device SwiftData store (Snappet Core), with modules:
**Gym Tracker / Kilter / Wardrobe / Festival / Household** (fitness+style+lifestyle), **Pomodoro / Habits / Journal** (productivity),
**Tip / Split Expenses / Budget** (finance) — highlight reels are session actions + the weekly cut,
not a tile (2026-07-15). Every app logs usage to Snappet Core; the Home dashboard aggregates
historical usage (Swift Charts). Full `xcodebuild` → BUILD SUCCEEDED; installs, launches, dashboard
renders.

🟢 **Feature-completeness pass on the 6 non-flagship apps (2026-05-31, issues #9–#14).** Each got one
coherent increment, implemented on its own branch by parallel agents and merged one-by-one:
**Pomodoro** session history + 7-day chart + persisted settings; **Habits** edit + 7-day backfill strip
+ 30-day rate; **Journal** tags + `.searchable`; **Tip** calculation history (its first `@Model`) +
editable presets + round-up; **Split Expenses** edit expenses/groups + manual settlements + **itemized
receipts** (scan with the camera or paste receipt text → per-item assignment with proportional
tax/discount + per-person split; iOS Vision / Android ML Kit OCR; mirrored on both platforms); **Budget**
edit transactions + month switcher + 6-month trends. Prompts in `pdd/prompts/features/12–17`. Tests:
each app has a `SnappetUITests/<App>UITests.swift` driving its flow; UI tests use a `-uiTestFreshStore`
launch arg (isolated in-memory store) for determinism, and since prompt 266 launch through `launchOnTestStore()`, which
confirms the store's invisible `uiTest.freshStore` marker before the first tap. **Verified on the iPhone 17 Pro sim: all 10 UI
tests green** (6 apps + `SuiteSmokeTests` + `WorkoutWalkthroughTests`) and `HighlightEngine` 18/18.
Remaining: data-dependent on-device runs (Workout needs Apple Watch workouts/Photos); the Budget
month-switcher's forward chevron is verified in-app but its synthetic XCUITest tap is flaky (harness
quirk, noted in the test).

### Built

- **`HighlightEngine`** (pure Swift package): `HeartRateSeries` (resample→smooth→%HRR→derivative),
  `HighlightSelector` protocol with `HRHighlightSelector` + `SceneHighlightSelector` stub +
  `FusionSelector`, `HighlightConfig` per-activity presets, `ReelPlanner` (pin budget-exemption +
  manual order), `HighlightFeedbackEvent` + `FeedbackSink`. **18 XCTest cases pass** (`swift test`).
- **iOS app** (`ios/App/Snappet`): `AppModel`, `HealthKitService`, `PhotoLibraryService` (+ limited-
  access mapping), `ReelExporter` (AVFoundation, shared `makeComposition`), `FeedbackStore`,
  `OnboardingView`, `MediaPicker` (PHPicker fallback), `WorkoutListView`, `ReelView`+`ReelViewModel`
  (auto-generate-then-edit with pin/reorder/restore + in-app `VideoPlayer` preview). Ship-prep:
  `PrivacyInfo.xcprivacy`, app-icon asset-catalog slot, display name.
- **Analysis tools** (`experiments/`): `media-hr-timesync` (P5) and `feedback-replay` (P6, + Fusion
  selector & tolerance sweep added to `hr-highlight-efficacy`). All run, seeded.
- **Verified**: 18 engine tests pass; whole app **type-checks vs iOS 18 SDK** (Swift 6, 0/0); **full
  `xcodebuild` compile+link for the simulator succeeds**; the app **installs, launches, and renders**
  the onboarding screen on an iPhone 17 (iOS 26.4) sim.

### Not yet done / known gaps

- ✅ **Flagship validated on a real device (P1, 2026-06-15).** Ran `RUNBOOK-device.md` on a physical
  iPhone (MrRobot): onboarding → Health + Photos permissions → workout load → media auto-discovery →
  HR/Fusion-ranked reel → preview → **export** all work, and it produced the **first real
  `highlight-feedback.jsonl`** (73 events; the `feedback-replay` tuner ranks 3 real configs end-to-end).
  Validation surfaced + fixed one P1 bug — see next bullet. 681/681 on-device unit tests green.
- ✅ **Reel export normalizes mixed orientation (2026-06-15, prompt 58, issue #139).** The flagship
  `ReelExporter` exported with no `AVVideoComposition`, so any reel mixing clip dimensions/orientations
  failed on device (`AVFoundationErrorDomain -11800` / `OSStatus -12902`) — invisible on the sim (no real
  footage). Now `makeComposition` returns a normalizing `AVVideoComposition` (render canvas + per-segment
  orient-then-aspect-fit), used by export AND preview. Closes the "mixed-orientation normalization
  deferred" gap. Device-verified on a Dance reel.
- ✅ **Photo highlights render (P8, 2026-05-31)** — `PhotoClipRenderer` turns photos into Ken-Burns
  clips interleaved into the reel (was: silently dropped). Builds on the sim; visual needs a device.
- ⚠️ **±90 s media↔HR padding**: P5's *model* says it's sound for skew+drift, but the real fix is TZ
  normalization (gross TZ errors → missing media); unconfirmed until measured on a device.
- ✅ **Flagship intelligence wired (#83, 2026-06-15, prompts 59+60).** The half-built moat is closed in
  two stacked PRs: **Step 2** ported the feedback-replay tuner into `HighlightEngine` as pure Swift
  (`FeedbackReplay`, parity-tested vs the Python harness) + an on-device read of the local JSONL
  (`AppModel.recomputeFeedbackTuning`, `exportAll`'s first caller) → a replay-derived HR-vs-scene
  weighting; **Step 1** added the real Vision scene scorer (`Services/SceneScorer`: saliency + sharpness
  + face/body presence) feeding `FusionSelector` via the `visualScore` seam. The scene term enters the
  blend ONLY when replayed feedback has tuned in a weight (gated — no change from intuition). Engine
  stays platform-free.
- 🟡 **Phase-0a verdict is NEEDS-REAL-DATA → now collecting.** The first real on-device
  `highlight-feedback.jsonl` exists (P1 validation); the on-device `FeedbackReplay` ranks real configs.
  Enough real sessions still decide the final HR-vs-content weighting — but the loop now runs on-device,
  not just in the Python spike.
- App-icon **art** + **TestFlight upload** deferred (need signing/art).

## Roadmap

See [`pdd/prompts/features/PLAN-ios-to-shippable.md`](../prompts/features/PLAN-ios-to-shippable.md)
for the prompt chain that drives v0.1 → a shippable v1. The cross-platform initiative plan (Phases 0–5)
lives in the web repo's `PLAN-snappet-mobile.md`.

**Next initiative (post-v1, planned 2026-06-01):** **Live Workout Capture + Video Studio** —
[`pdd/prompts/features/live-workout-studio/`](../prompts/features/live-workout-studio/PLAN.md)
(`RESEARCH.md` + `PLAN.md` + A1). Adds a watchOS companion for live HR/timers/background to WorkoutTracker,
session media tagging, an enriched summary, a CapCut-style clip editor, engine-driven highlight generation,
and share/save — bridging WorkoutTracker to `HighlightEngine`. Tracking: GitHub issue
[#15](https://github.com/harshal2802/snappet-mobile/issues/15).

🟢 **Kilter Board mini-app (#35)** — browse the read-only climb catalog, render a climb on the
board, log Flash/Sent/Project/Attempt, review history, QR-share climbs, and (gated, device-unverified)
light the physical board over BLE.

🟢 **Wardrobe mini-app (wardrobe prompt 01, 2026-07-11)** — "your private AI stylist": local-first
digital closet (capture → VisionKit-style subject lift → on-device tagging, optionally sharpened by
Apple Intelligence), a **For You** suggested-outfits feed + custom occasion generator (pure
`OutfitComposer` — deterministic, explainable, owned-items-only), item-scoped style-coach chat,
flat-lay board, wear log/cost-per-wear, suite-backup coverage. First **Lifestyle**-category module
(rose accent). SwiftData models kept CloudKit-compatible so live sync later is config, not migration.
Device legs owed: real-garment capture + Apple-Intelligence pass. Wireframes:
`docs/ux-research/wardrobe/`.

🟢 **Festival mini-app (festival prompts 01–03, 2026-07-16/17)** — "lineups, sets & your night": the
module owns the lineup domain (festivals → days → stages → sets) as hosted `.fpack` packs from
`music-festivals/` on the Snappet Pages site (the Kilter catalog shape — provider→validator→store,
one user-initiated GET, offline all weekend), while being at a set rides a **dance-discipline
`WorkoutSession`** (watch HR, Live Activity, recorded clips attach as session media). Shipped: pure
domain + `FestivalSetMatcher` (01, #292); the shell — App Library tile (UV-orchid accent,
second Lifestyle resident), catalog empty state/browse/installer, day schedule with ★ plan +
clash marks + the NOW set, and the "I'm here" live sheet (02, #293); then the payoff (03) —
`FestivalTagSync` auto-tags every clip to its set (attendance stretches as hints, silent
Camera-app discovery), the tag-review timeline sheet ("Needs you" with machine reasons, keep-all),
artist·stage Clips posts behind the one 🎪 chip, set detail (set-window HR curve + peak-at-the-drop
callout), set/festival reels through the SHARED `ReelView`, and the recap ranking artists by your
peak HR. Queued: plan notifications + recommender (04), QR share (05). Device/deploy legs owed:
hosted fetch once the web PR deploys, watch-HR at a real set, Camera-app round-trip + reel export
on device. Wireframes: `docs/ux-research/festival/`.

🟢 **Household mini-app (household prompt 01 / 156, 2026-10-04)** — shared chores, worked through
together: one house goal and reward, no leaderboard (wireframes `docs/ux-research/household-chores/`).
P1 is one phone (Today · All chores · Week, the chore editor with an "every N days after it's done"
repeat, rotation / one person / up for grabs, a starter board, chore XP into the buddy's ledger under
the shared 300/day cap). The data is an **append-only op log** folded by a pure, order-independent
`ChoreBoard`; its v1 JSON wire format (`pdd/context/household-wire-format.md`) is the contract for P2's
phone-to-phone sync on the home Wi-Fi (Bonjour + TLS-PSK, iPhone and Android) and P4's Kotlin port.
Sage accent; third Lifestyle resident. **P2 (prompt 157)** adds phone-to-phone sync for iPhones on the same
Wi-Fi: one-time invite QR/link (a token, never the key), Bonjour discovery, an HKDF + ChaCha20-Poly1305 channel,
version-vector op exchange, the Household tab (names, members, phones, Sync now, invite, join), and the Today
sync pill. **P3 (prompt 158)** adds the cooperative layer: a shared house pet (the buddy creature; level from
uncapped house XP, mood from overdue chores and goal pace, never naming anyone), house streak, pause, fair share
with a balance pill, lean-toward-lighter-share rotation, help requests (ask / take it), thanks, and a weekly
"Week in the house" recap with a thank-you line for every member. **P4 (prompt 159)** adds the Household widget
(Home + Lock Screen, tick off in place), a Chores page on the watch, and power hours (a timed blitz with a Live
Activity on every phone), plus a Local-Network-off banner. Not in this round: Android (protocol spec is ready),
Wi-Fi Aware, background notifications.

🟡 **Kilter create-a-climb (2026-06-09).** The module is no longer browse-only: users author climbs, either
by hand (tap holes on an editable board) or with the **on-device board-explorer transformer** (✨ Generate,
ONNX, lazy-downloaded). Every save is validated against the downloaded dataset + prior creations and given a
**deterministic content uuid** — the *same holds on iOS and Android collapse to one id* (UUIDv5, shared
golden vector). Live BLE preview + frames export round it out. **iOS:** PRs #63→#64→#65 (prompts 30–32).
**Android:** full Kotlin/Compose mirror (prompt `33-android-create-climb.md`) — `:app:assembleDebug` +
`:app:testDebugUnitTest` green (golden UUID matches iOS). Device-pending on both: real model download +
on-device ONNX inference, BLE draft-lighting.

🟢 **Kilter opt-in on-device catalog (2026-06-05, #42, `22-kilter-opt-in-catalog.md`).** The app ships
**no** Aurora climb data — the bundled `kilter.sqlite3` is gone from both platforms. On first open the
Kilter module shows an opt-in **"Get the climb catalog"** screen (surfacing Aurora's Terms of Use) that
imports a user-supplied `.sqlite3` (iOS **Files** / Android **SAF**) into `KilterCatalogStore`; the
existing `KilterCatalog` reader opens it from there and every browse/detail/log/illuminate feature works
unchanged. A `KilterCatalogProvider` seam (FileImportProvider shipped; AuroraSyncProvider an inert
Phase-2 stub) keeps the read path source-agnostic; a `KilterCatalogValidator` rejects malformed files.
Removes the redistribution exposure (#32 OQ#11.2) **architecturally**. A synthetic, zero-Aurora-data
fixture (Python generator verified locally + in-code `KilterCatalogFixture` on both platforms) drives the
tests. Authored on Linux — `xcodebuild test` (Mac) + Android `connectedDebugAndroidTest` owed at the
merge gate.

🟡 **Kilter create-a-climb — authoring (2026-06-09, `30-ios-create-climb-identity-dedup.md`, PR 1/3).**
The module is no longer browse-only: a manual hold editor (`CreateClimbView` + `KilterEditableBoardView`,
tap-to-cycle role) produces a real climb, validated against the whole downloaded dataset + previously
created climbs (`KilterDuplicateChecker`) and given a **deterministic content uuid**
(`KilterClimbIdentity` — same holds ⇒ same uuid on every device, the cross-device-identity requirement)
before persisting as a `KilterCreatedClimb`. Created climbs surface under a **Mine** browse filter and
reuse the existing detail/render/BLE/logging path via a `KilterClimb` adapter. iOS-only so far. **Next:**
PR 3 adds live BLE preview + frames export. Pure logic is sim-tested (`KilterCreateClimbTests`); the
on-board author→illuminate path is device-pending.

🟡 **Kilter create-a-climb — on-device generator (2026-06-09, `31-ios-onnx-climb-generator.md`, PR 2/3).**
The ✨ Generate tab in `CreateClimbView` runs the board-explorer's quantized **ONNX transformer**
(`model.q.onnx`, lazy-downloaded by `KilterGeneratorAssets` from the existing host) to design a climb for
a chosen size / angle / target grade. The decode is a pure Swift port (`KilterClimbGenerator` over a
`KilterLogitsProviding` protocol — unit-tested with a stub, no ONNX) behind a thin ONNX Runtime edge
(`KilterORTSession`, the only `import OnnxRuntimeBindings`; isolated in the `KilterGeneratorRuntime`
actor). Adds the `onnxruntime` SPM dependency. Generated climbs save through PR 1's dedup + content-uuid
path (`source = "generated"`). Sim-tested (`KilterGeneratorTests`, 467 total green); **device-pending:**
a real model download + an on-device inference run + frames-parity spot checks vs the web explorer.

🟡 **Kilter create-a-climb — polish (2026-06-09, `32-ios-create-climb-ble-preview-export.md`, PR 3/3).**
Closes the arc: `CreateClimbView` now lights the climb being authored/generated on a connected board over
BLE (reusing `KilterCatalog.holds` + `KilterBoardController.illuminate`), and both create tabs +
`KilterShareView` export the climb's `p…r…` frames (Copy / Share) so an authored climb is portable as
text. Full suite green (467); **device-pending:** BLE draft-lighting + clipboard/share on hardware.
Create-a-climb (PRs 30→31→32) is feature-complete on iOS; the Android mirror is still owed.

🟢 **Kilter rich session (2026-06-05, `pdd/prompts/features/18-ios-kilter-rich-session.md`).** Brought
the Live Workout toolkit to a climbing session by **reuse, not rebuild**: live HR (Apple Watch *or* a BLE
chest strap, via a `LiveMetricsContext` that decouples `LiveMetricsCoordinator` from `WorkoutSession`),
per-climb timing + attempts, photo/video auto-discovery (`SessionMediaService`) with clip→climb tagging, a
one-tap highlight reel (`HighlightEngine.Workout(.climbing)` + `ReelExporter`), a Lock Screen / Dynamic
Island Live Activity (`KilterActivityAttributes` + a dedicated controller/widget), and a rich
`KilterSessionDetailView` summary (HR zones, grade pyramid, per-climb timeline). All data-model changes are
additive (SwiftData lightweight migration); pure cores (`KilterSessionStats`, `KilterWorkoutBuilder`,
`KilterLiveSnapshot`) are unit-tested. **Verified on the iPhone 17 Pro sim: 266 unit tests green**;
`HighlightEngine` 18/18. Device-only paths (live HR, Live Activity render, board auto-session-open, Photos
discovery + reel export) are deferred to a real board + watch/HR band.

🟢 **Kilter clip-scoped editing (2026-06-05, `20-ios-kilter-clip-scoped-editing.md`).** Tapping a Kilter
clip opens a scope-filtered Studio (one clip, or a climb's clips via "Edit all · N", or session-wide),
with a floating Climb panel to edit the climb's log in place — all sharing one session `StudioProject`.

🟢 **Studio overlays & grids (2026-06-05, `21-ios-studio-overlays-grids.md`).** Editor + browse polish:
the Kilter browse bar's grade filter split into **two independent chips** (Min / Max); a **climb-name
overlay** (a lower-third `OverlayItem.Kind.climbName` auto-filled with name · grade · angle from
`KilterLogEntry`, a setter toggle from the catalog, freely editable, time-gated + keyframable like text);
a **timeline lane** to move/trim any overlay's on-screen window; and **PiP grids** — PiP gained optional
per-axis size (`normalizedWidth/Height`, default = `scale`, back-compatible) for true split-screen, with
one-tap collage presets (`StudioGridLayout`), corner-resize handles, and rule-of-thirds snap guides. Pure
cores (`KilterClimbCaption`, `StudioGridLayout`, the new `StudioProjectEditor`/`ClipEditGeometry` ops) are
unit-tested. The render paths were since **device-verified** (see the next entry).

🟢 **Studio overlay/PiP polish — DEVICE-VERIFIED (2026-06-06, PRs #46/#48/#49).** A run of editor fixes +
features, all **verified on a physical iPhone (MrRobot)** via a screenshot/recording capture loop — incl.
the export path. **Placement**: PiP/base cells were offset + overflowing; root-caused to the wrong render
origin (the `AVMutableVideoCompositionLayerInstruction` space is **top-left**, like the device-verified
`cropTransform` — NOT the Core-Animation overlay's bottom-left) and aspect-**fill** (a layer instruction
can't clip a sub-rect, so it spilled). Fixed: drop the Y-flip, aspect-**fit** (`fitTransform`), and a
source-aspect default frame. **Resize**: corner-drag now **aspect-locks** to the footage (box hugs the
video) and is **flicker-free** — the live-resize had been a SwiftUI drag-feedback loop (a `@State` driven
from the handle's own gesture re-positioned the handle); rewritten to the canonical `@GestureState`
pattern with the gesture-hosting handles anchored at the committed size. **Deleted clips stay deleted**
(prompt 296): the optional `StudioProject.removedMediaIDs` lists the media the user deleted from the
timeline, so the next open does not add them back as new footage (`StudioEntry.reconciled`; they return
only when the scope being opened would otherwise be empty). **A baked clip keeps its heart-rate
timing** (prompt 305): the optional `SessionMedia.bakeTimeMapData` records how the baked video's time
maps back to the recording (start trim, speed, joined parts), and every heart-rate reader gets a clip's
capture time from `ClipCaptureClock` (`offsetSec` + the map), so an HR tile added after "Save to
original" is on the right seconds; not yet run on a phone. Checked in the running editor on the
simulator (prompt 306, `StudioHRTimingUITests`): the DEBUG-only seed `-uiTestSeedStudioHRTiming` gives
the Studio a generated video, a ramp heart rate and rows as a bake writes them, and the preview tile
and the export read the mapped seconds; the Photos write itself is still device-only. **One heart-rate
resolver** (prompt 309): `ClipHeartRate.resolve` decides which samples belong to a clip and what numbers
are shown (window, edge readings, the reading at a moment, peak, average, rounding, zone, "no data"), and
the feed overlay and its viewers, "Share with heart rate", the poster chip, the activity pages' average,
the Studio (preview tile, HR-window sliders, export, bake) and the reel scorebug (`ReelHeartRate`) all
call it; what a surface may do differently is a field of `ClipHROptions`. **"Share with heart rate" is
drawn by the Studio's compositor** (prompt 334): `ClipShareScene` (pure) maps the share's plan to one
trimmed clip, the post's tile where a post draws it, and the post's title, and `StudioComposer.assemble` +
`StudioCompositor` render it like a Studio export (unit-tested and in the golden frames on the simulator;
the phone's encode on a real Photos video is not yet run). The reel scorebug (`ReelExporter`) and the
shared rally video (`RacketVideoLibrary`) are the two burn paths still on the Core Animation tool. The poster chip and the
activity average now show the overlay's PEAK and AVG, a photo is read 10 s either side of its moment
everywhere, and a reel's scorebug reads each clip's own heart rate while it is on screen (it was the whole
session stretched over the reel), from the clip's own session, with no scorebug over a clip that has none
(`ReelHeartRate`: sessions, runs, placements). A clip's Studio edit (`ClipStudioEdit.byMedia`, one lookup
per list) reaches Recap, the activity pages, the Kilter library and the festival set screen as well as the
Clips feed, with the still at the first kept frame; only the projects of the sessions shown are opened
(Recap per card through `ClipStudioEditCache`, not in the feed's signature). Footage more than 90 s outside
the recording on either side has no heart rate, a recorded sample counts once in AVG, and a surface with no
chart (activity row, Recap chip) prints a number only when a recorded sample lies in the clip's window. The
reel preview and the export read the scorebug from the same placements. `ClipHRCrossSurfaceTests` compares the surfaces with each other. **Resizable base video**: an
optional `StudioProject.baseFrame` places the main track into a collage cell (a draggable "Main" frame +
a Grid-tool toggle). **Rich text**: text/climb-name now **wrap to ~0.9 of the video width** (preview +
export, the export box measured via `NSAttributedString.boundingRect`) so captions never spill, plus a
**Style** sheet for text colour / highlight background / font preset (`StudioFont`) / bold / italic —
rendered identically in preview and the exported file. One migration crash was caught + fixed on device:
new `OverlayItem` style fields shipped non-optional → Swift's synthesized `Decodable` threw on old saved
overlays; made optional-backed with computed defaults (the codebase's migration-safe pattern), guarded by
a decode-from-old-JSON test. Full suite green (**301 unit + 15 UI**). All 5 surfaces (placement, resize,
text+styling, base cell, **export**) confirmed working on-device.

🟢 **Gym clip-tap → scoped Studio; single-clip editor retired (2026-06-17,
`73-ios-workout-clip-tap-studio-parity.md`).** Brought the WorkoutTracker session detail to Kilter
parity: tapping a video clip now opens the CapCut-style **multi-clip Studio scoped to that one clip**
(`focusClipMediaID` + `visibleClipMediaIDs=[clip.id]`) — the same editor the Kilter side opens per-clip —
instead of the old single-clip "Edit Clip" sheet; the session-wide "Edit in Video Studio" button still
opens it unscoped. New `StudioEntry.resolveProject` reconciles videos discovered after the project was
created (mirrors Kilter) so a scoped open is never blank. With both clip paths through the one Studio, the
old stack was **deleted as dead code** — `ClipEditorView`/`ClipEditorViewModel`, the `@Model ClipEdit` +
`TextOverlay`, and the `VideoStudio`/`EditPlan` render engine — leaving the multi-clip
`StudioProject`/`StudioComposer` as the single editor + render engine. First intentional `@Model` removal
from the schema/backup (destructive to legacy single-clip edits — accepted, alpha; see decisions.md).
Build + `SnappetTests` green; the UI walkthrough's clip-tap step now drives the Studio.

🟢 **Kilter board design: size on the climb page, size-accurate render, color-blind hold shapes
(2026-06-07, `FEAT-board-size-render-and-colorblind-shapes`).** iOS + Android. The physical board-size
preference moved onto the browse filter bar as an inline **Size chip beside Layout** (shown when a layout
offers >1 size; cached, seeded/reset per layout). The on-screen board now **renders at the selected
size** — `renderHoles(forLayout:sizeId:)` bases the grid + aspect + hold normalization on the holes
wired for that `product_size` (the `leds` hole set), so a smaller board reads shorter and the lit holds
reshape with it (sizeId 0 / no-LED sizes fall back to the whole layout). And lit holds are now
**shape-coded by role** (start triangle / hand circle / finish square / foot diamond — a color-blind
redundant channel via the pure `KilterHoldShape`, colors kept, legend teaches it). No real board photos —
they're copyrighted Aurora assets the repo can't ship (#42), so the schematic was made size-accurate
instead. Off-device verified (new size-geometry + shape-mapping tests on both platforms, prior LED test
green, 3rd fixture size mirrored across all four sources). **Device-unverified**: that the size-coded
schematic + shapes read better on a real screen for a color-blind climber.

🟢 **Kilter: "No matching" tag + board-size download filter (2026-06-07).** iOS + Android. The climb
screen now shows the Kilter **"No matching"** rule (whether the setter forbids matching hands on a hold)
as a tag, read from the real catalog's `climbs.is_nomatch` column (grounded by inspecting the actual
165 MB Kilter dataset — 73,864/344,504 climbs flagged; `hsm` is unrelated), with a pure
description-note fallback for older catalogs. The **download** flow gained a **board-size** filter that
keeps only climbs physically fitting a chosen size — mirroring the Board Explorer's
`c.edge_* ⊆ product_sizes.edge_*` rule; sizes come from the installed catalog (hidden on a first-ever
download). Both newer columns (`is_nomatch`, `product_sizes.edge_*`) are PRAGMA-guarded and degrade on
catalogs that lack them. Off-device verified (match read, size-box read, the size-fit filter, and the
pure detector — both platforms; fixture extended across all four mirrors).

🟢 **Kilter download: board-first, end-user-friendly (2026-06-07).** iOS + Android. The catalog
download was a 12-field power-user form; reshaped around the one thing an end user knows — **which board
do you have.** The sheet is now **Your board** (Layout + Size) + **How many climbs** (a cap) + Download,
with the host URL under Advanced. **Layout + size are the only download filters** (they define your
physical board); angle/grade/quality/ascents/setter/name/benchmark moved to **browse-time** (already in
the list + Filters sheet). The size picker works on a first download via an embedded known-Kilter board
table (`KilterCatalogOptions.boards`, real `product_sizes.edge_*` fit boxes — board *dimensions*, not
climb data, #42-consistent); the chosen size's box trims the catalog to fitting climbs. Compiles clean
on both platforms; no UI test touched the removed controls.

🟢 **Kilter browse: live climb count + Clear (2026-06-07).** iOS + Android. The catalog list shows a
**live "N climbs" count** for the current search + filters (a true `count(filter)`, not the capped list)
with a **Clear** action when a search/Saved/extra filter is active — immediate feedback that makes
searching friendlier. New `count` unit test on both platforms.

🟢 **Flagship reel flow: recoverable dead ends + a real export payoff (2026-06-10, prompt 44,
issue #72).** iOS. Every reel/workout dead end is now actionable, driven by the pure
`ReelFlowPolicy` (copy + action selection, regenerate confirmations, export destination + sweep,
activity icons — `ReelFlowPolicyTests`) rendered through one `RecoveryUnavailableView`: export
failure → Retry with pins/removals/order intact (new `.exportFailed` state); Photos-denied →
Open Settings (never the fetch-blind "Select clips"); the workout empty state is truthful about
invisible HealthKit denial (Refresh + Open Settings). The success screen plays the exported reel
as an auto-playing looped hero with add-only **Save to Photos** + Share; exports persist in
`Application Support/Reels` (backup-excluded, keep-latest sweep) instead of tmp; highlight rows
show `PHCachingImageManager` poster thumbnails and workout rows activity icons.
**Device-pending**: the full flow on hardware (real export, Photos save, Settings round-trips,
haptics).

🟡 **Home is an actionable daily home (2026-06-10, prompt 46, issue #71).** iOS. `SuiteRouter` is
hoisted to the shell (`RootShell` owns tab + path; `open(module:)` is the deep-link entry —
groundwork for QR #75 / App Intents #81), so Home can route: an "Up next" section of tappable
Today cards (habits left, resume workout, focus minutes, budget month pace, plan a climb session)
derived by the pure `TodayDigest` (`TodayDigestTests`) from the same SwiftData rows the modules
query — each card renders only when its data exists; activity-feed rows deep-link into the module
that logged them; a fresh install gets a flagship CTA hero that lands in Workout Reels onboarding
(plus a featured flagship card atop the App Library, and the Home glyph moved off the app-grid
symbol to `house.fill`). Apps-tab navigation and the `apps`/`-uiTest*`/`-screenshotModule` launch
hooks unchanged. **Simulator-pending**: the card routes + first-run hero + full XCUITest suite
(the orchestrator's verification pass).

🟢 **Data safety: suite backup/export/restore + visible corrupt-store fallback (2026-06-10,
prompt 47, issue #68).** iOS (mirrors Android #84). Apps → toolbar → **Back up & restore**:
"Back up my data" serializes every `SnappetSchema` model into ONE versioned JSON file via the
suite's first `.fileExporter` (`Core/SnappetBackup` — explicit Codable Rows with a tripwire
test against schema drift; exact-Date encoding; HR series at full fidelity, compact JSON);
"Restore from backup" decode-validates, confirms, then replace-everything in a single save.
Per-module exports where format matters: Journal→Markdown, Budget/Split Expenses→CSV, workout
history→JSON, and `FeedbackStore.exportAll()`→JSON (its first call site). And the silent
corrupt-store fallback (`SnappetApp`'s `try?`→in-memory branch) is now captured in
`StoreHealth` and rendered as a persistent banner ("changes made now won't be saved") offering
restore-from-backup or a confirmed store reset — testable via `-uiTestCorruptStore`.
**Device-pending**: a real Files/iCloud Drive export+restore round trip.

🟡 **Fitness IA cleanup (2026-06-11, prompt 48, issue #74).** iOS. The two near-identically named
fitness cards are disambiguated: the gym tracker's display title is now **"Gym Tracker"**
(persisted id stays `workout-log` — `UsageRecord`s and routes key on it; Home feed rows now
caption with registry display titles), its subtitle advertises the video studio, and the two
modules cross-link ("Looking for your Apple Watch workouts?" on the tracker dashboard — empty
state included — and a Gym Tracker footer row in the Reels list). The tracker's section control
is **text-labelled** (Dashboard / Library / Routines / History; the "Exercises" segment was renamed
**Library** in workout-redesign E3 — a discipline-spined library of all workout types — with the
`browse` case id + the `workout.sectionPicker` a11y id unchanged; native segmented style kept so
XCUITest `segmentedControls` queries still resolve) with Settings moved to a toolbar gear that
pushes `WorkoutSettingsRoute`. The multi-clip studio is surfaced at module level: a dashboard
**Video Studio** card (Open-in-Studio rows for recent video-bearing sessions, a how-to hint
before any exist), a Studio badge + leading-swipe shortcut on media-bearing History rows, and the
session-detail button renamed "Edit in Video Studio" — all opening the same project through the
pure-cored `StudioEntry` (`StudioEntryTests`). **Simulator-pending**: the updated
walkthrough/UI-test suite (orchestrator's verification pass).

🟡 **Kilter un-buried (2026-06-11, prompt 49, issue #75).** iOS (the sibling of Android #94).
Sessions and create-a-climb leave the ellipsis menu: a visible **`+` Create climb** toolbar button
and an **idle Start-session bar** in the slot the green live bar takes over when active (start/end
left the menu — the bars own the lifecycle). Logging with no session live **auto-starts one**
(source `"auto"`, the BLE-connect parity; `start` folds recovery so an open session is adopted,
never forked) with an undoable "Session started" capsule — Undo keeps the log, detached. The
first-run catalog gate now **leads with Download** (Import secondary; boardlib/stale-account copy
replaced with user-terms captions — ToU posture unchanged). The shared HR profile gets a Kilter
Settings row + an inline "set up your heart-rate profile" affordance on default-ceiling summaries
(the summary ceiling resolves snapshot → live profile → 190). And `snappet://` is **registered**
(`CFBundleURLTypes`): a shared climb's QR scanned with the iOS Camera opens Snappet on the climb —
`RootShell.onOpenURL` → pure `SnappetDeepLink`/`KilterDeepLinkRouting` → one-shot
`SuiteRouter.pendingKilterClimb`, with a graceful "not in your catalog" landing (the in-app scanner
routes the same way now). **Simulator-pending**: unit + UI suites, `xcrun simctl openurl` cold/warm.
**Device-pending**: real Camera QR scan, BLE auto-start parity.

🟡 **OS integration — Phase 1: App Group + widget Today snapshot (2026-06-15, prompt 54, issue #81).**
iOS. Opening the suite to the OS (home-screen widgets → App Intents → Spotlight) in four stacked PRs;
this first PR is the foundation. An **App Group** (`group.com.snappet.app`) now sits on the app + the
`SnappetWidgets` extension, and the app publishes a small versioned **read-only snapshot**
(`Shared/SnappetWidgetSnapshot` + `WidgetSnapshotStore`) the widget will read — chosen over moving the
live SwiftData store into the App Group (decisions.md: isolates the widget from `SnappetSchema` churn,
no store-location migration, no cross-process locking, fully unit-testable). The snapshot is built by
the pure `WidgetSnapshotBuilder` (reusing `TodayDigest` + `HabitMilestones.streak`) and published by
`WidgetSnapshotService` on `scenePhase` from `RootShell` (no-op under the `-uiTest*` args so test runs
can't leak a snapshot file). `dayStreak` is the Home dashboard's suite-engagement streak via the shared
pure `TodayDigest.activityStreak` Home itself now uses — not a per-habit streak — so the widget can't
diverge from Home. **Verified**: app + watch + widget build, sign, embed with the new entitlement on the
sim; `WidgetSnapshotTests` (codec round-trip, missing-key/future-version back-compat, builder + streak
parity) + full unit suite green; UI suite green. **Device-pending**: the group must be registered under
the signing team in the portal for a device/TestFlight build, and the home-screen widget actually
rendering the snapshot (the Simulator does provide the container, so the file edge runs on the sim) —
both land verifiable with the Phase-2 widget UI. **Next**: Phase 2 (Today
widget + interactive check-off AppIntent via an App-Group outbox), Phase 3 (App Shortcuts), Phase 4
(Spotlight).

🟡 **OS integration — Phase 2: Today widget + interactive check-off (2026-06-15, prompt 55, issue #81).**
iOS. The springboard now has a **Today** widget (`SnappetWidgets/TodayWidget`, small + medium) reading
Phase 1's App-Group snapshot: day streak + habits remaining, and on medium an **interactive habit
checklist** + a **Start focus** button. Check-off works **without opening the app** via `ToggleHabitIntent`
(`Shared/`, `openAppWhenRun=false`) → it writes an App-Group **outbox** (`WidgetOutbox`, a directory of
one-file-per-toggle, race-free) + optimistically updates the snapshot; the app drains + reconciles into
SwiftData on foreground via the pure, idempotent `HabitCheckoffReconciler` (removing outbox files only
after a successful save). Start-focus is `Link(snappet://pomodoro/start)` → new `SnappetDeepLink.startFocus`
→ `SuiteRouter.pendingPomodoroStart` → `PomodoroRootView` starts the app-owned timer. The 3-lens
adversarial review caught + fixed 3 real issues: day-staleness (a snapshot built before midnight showed
yesterday's checks as today's, and a first tap silently no-op'd — fixed with the pure
`SnappetWidgetSnapshot.resolvedForDisplay`), the widget check-off not logging the `UsageRecord` that
drives the headline streak (now mirrored), and orphan completions for deleted habits (planner orphan
guard). **Verified**: app+watch+widget build/sign/embed; `WidgetOutboxTests` + `WidgetSnapshotTests`
(reconciler truth table incl. orphan/loggedAt + resolvedForDisplay staleness) + extended deep-link route
tests + full `SnappetTests` 665 green; UI suite green; `xcrun simctl openurl snappet://pomodoro/start`
routes to Snappet. **Device-pending**: the widget rendering on the springboard + a real check-off tap
firing the AppIntent. **Next**: Phase 3 (Siri AppShortcuts), Phase 4 (Spotlight).

🟡 **OS integration — Phase 3: Siri / Shortcuts App Shortcuts (2026-06-15, prompt 56, issue #81).**
iOS. The suite is now sayable + scriptable. A `SnappetShortcuts: AppShortcutsProvider` (app target)
vends 5 App Shortcuts over intents in `Shared/`: **StartPomodoro** ("start a focus timer" — the #81 AC),
**CheckOffHabit** (resolves a habit by name via a snapshot-backed `HabitEntity`, persists via the
Phase-2 outbox WITHOUT opening the app), **QuickJournal** (dictated note → prefilled new entry),
**StartRoutine** (opens the gym tracker), **OpenModule** (jump to any mini-app). Reuses Phase 2's two
cross-process channels rather than adding a third: check-off → the `WidgetOutbox`; the open-app intents
→ a new typed App-Group `AppActionInbox` the `RootShell` drains on foreground and dispatches through the
existing `SuiteRouter` deep-link paths. **Verified**: app+watch+widget build (intents/AppEntity/AppEnum/
provider compile + register); `AppActionInboxTests` (codec + module-id map + HabitEntity mapping) + full
`SnappetTests` 670 green; UI suite green. **Accepted residual**: StartRoutine opens the tracker rather
than auto-launching a named routine (deferred). **Device-pending**: real Siri phrases, the Shortcuts-app
gallery listing, donation. **Next**: Phase 4 (Spotlight indexing + deep-link routing) — the last phase.

🟢 **OS integration — Phase 4: Spotlight + deep-link routing (2026-06-15, prompt 57, issue #81 — COMPLETE).**
iOS. The suite's content is findable in Spotlight: `SpotlightIndexer` (CoreSpotlight edge) indexes the
873-exercise catalog + the user's created climbs as `CSSearchableItem`s whose `uniqueIdentifier` IS the
`snappet://` deep-link URL — so a result tap (via `.onContinueUserActivity(CSSearchableItemActionType)`)
routes through the SAME `RootShell.handle(_:)` as `onOpenURL`: `snappet://exercise/<id>` opens the gym
tracker's exercise detail; created climbs reuse the existing `snappet://kilter/climb/<uuid>` route. The
spec building is the pure, tested `SpotlightCatalog`. **Verified**: app+watch+widget build;
`SpotlightIndexTests` (spec ids/fields + identifier→route round-trip + parse) + full `SnappetTests` 680
green; UI suite green. **Accepted residual**: journal entries aren't indexed (no stable id — a follow-up
once `JournalEntry` gains a `uuid`); custom exercises likewise. **Device-pending**: real Spotlight
visibility + a result tap. **This completes issue #81** — the suite now has home-screen widgets
(streak + interactive habit check-off + Start focus), Siri/Shortcuts App Shortcuts, and Spotlight, all
on a shared App Group, entirely on-device. With #81 done the #100 iOS tracker is **15/16** — only
#83 (flagship intelligence, P3/L) remains.

**#83 flagship intelligence (2026-06-15, prompts 59+60, two stacked PRs).** Prerequisite cleared first:
the flagship reel flow was device-validated (P1) and a real export bug fixed (#139/#140). Then **Step 2**
(`FeedbackReplay` in the engine, parity-tested vs the Python harness; on-device replay of the local
JSONL → replay-derived weighting) and **Step 1** (`SceneScorer` — real Vision saliency/sharpness/presence
→ `FusionSelector.visualScore`, gated behind replayed-feedback tuning). Engine stays platform-free
(`swift test` green); scene fixture penalizes blurry/empty frames. **This completes #83** — with it the
#100 iOS tracker is **16/16**.

🟡 **Android Wave 3 — reels, BLE HR, Kilter share, Today home (2026-06-15, prompts 61–64, issues #90
#92 #91 #99).** Android. One wave PR closing four product-review issues. **#90:** the flagship Workout
Reels screen is rewritten in user language with a real "Coming to Android / Notify me" control (the
permanently-disabled emulator-blaming button is gone), and the first pipeline slice — `ReelRanking`, a
pure Kotlin port of the iOS HighlightEngine — lands JVM-tested. **#92:** the standard BLE Heart Rate
Profile (0x180D/0x2A37) is ported (`HRMeasurementParser` + `HeartRateZone` + `HRStats`/`HRVMetrics`,
all pure/tested; `BleHeartRateSource` is the thin edge with a default-deny RR-trust gate); a tappable
**session detail** (grade pyramid + per-climb timeline + HR summary) is driven by the pure
`KilterSessionStats`; sessions persist avg/max HR via a non-destructive **Room v4→v5 AutoMigration**
(nullable columns, committed schema, extended baseline test; Wave 2 shipped no schema change, so this v5
is the only bump and stands as-is). **#91:** the Kilter share loop closes —
QR render (zxing) + scan (CameraX + ML Kit), the `snappet://kilter/climb/<uuid>?angle=<n>` deep link
(pure-parsed, the iOS-compatible scheme), and paste-frames import, reusing the UUIDv5 identity. **#99:**
the Today tab becomes a daily home — feed rows show display names and deep-link in, actionable cards
(habits with inline check-off, focus) deep-tap in, and **Jetpack Glance widgets** (headless habit
check-off + focus) plus 4 static launcher shortcuts ride a shared `SuiteRouter`; cards and widgets read
ONE pure `TodayData` aggregator. **Verified**: `:app:testDebugUnitTest` (124) + `:app:assembleDebug`
green; androidTest compiles. **Device-pending**: live strap bpm, the instrumented v4→v5 migration run,
camera QR scan, Glance render + on-launcher check-off, shortcuts, and the full Reels device pipeline.

🟢 **Android Continuous-polish batch (2026-06-15, prompts 65/66/67, issues #97/#98/#93).** Android.
Three polish issues in one PR. **#97 (design tokens + motion):** one page gutter (`Spacing.pageGutter`,
16dp) + one card radius across the module roots, a single `Color.kilterAccent()` (no raw amber hex left
in Kilter), and one structural-transition spec (`Motion.snappetSurfaceTransition`, slide+fade, instant
under reduce-motion) shared by the tab switch, the workout EXERCISE→REST→DONE change, Kilter's
sub-screen swaps, and the library NavHost (no more 700ms crossfade); Kilter's count rolls, list rows
animate, and the session banner springs — all reduce-motion-gated. **#98 (accessibility):** pure
`ChartAccessibility` summaries give every silent Canvas (Home/Pomodoro bars, Budget donut, KilterBoard)
a `contentDescription`; the habit DayCell is now a `Role.Checkbox` with Done/Not-done state + ≥48dp
targets; the bar charts gained weekday labels, a today-highlight, and value annotations. **#93 (Kilter
delight):** a live "≈ V5 at 40°" manual-editor grade chip (pure linear model, meta-only — no ONNX) that
persists into `predictedGrade`; sibling swipe in detail (`HorizontalPager` over the browsed list);
**Plan a session** (pure ported `KilterRecommender` + `KilterPlanScreen`); and distinct log icons
(Attempt → Replay, Project → Flag) with long-press status tooltips. **Verified**: `:app:assembleDebug`
+ full `:app:testDebugUnitTest` green (new `KilterRecommenderTest`, `KilterManualGradeTest`,
`ChartAccessibilityTest`). **Device-pending**: real TalkBack verification (#98); swipe/estimate/Plan
end-to-end need a real catalog (#42) + installed generator meta on the emulator (#93).

🟡 **Clips feed — video/photo-first tab (2026-06-21, prompt 82, vertical slice).** iOS. A new bottom
tab **Clips** (Home · Clips · Recap · Apps; `SuiteTab.clips`, `snappet://clips`) — an Instagram-style
feed where the media IS the post: one post per exercise/climb, its clips a swipeable carousel, each
poster burning in the live HR scorebug (the editor's `HRTileView .scorebug`) + the climb/exercise name.
Derive-on-read over `SessionMedia` + the session models via the pure `ClipFeedComposer` (one post per
`FeedMedia` group; unit-tested in `ClipFeedComposerTests`) — **no new store**, the session stays the
single source of truth. The ⋯ menu reuses existing entry points: Edit this clip / Edit all · N
(`StudioEditorView` scoped via `StudioEntry`), Go to session (`SuiteRouter` open+push). Distinct from
the Recap card feed. **macOS gate passed (2026-06-21):** authored on Linux, then compiled + run on
Xcode — `ClipFeedComposerTests` (7) + the whole `SnappetTests` suite (1437, 0 failures) green, a new
`ClipsFeedUITests` (tab order Home·Clips·Recap·Apps + empty state) green, 0 warnings in the new files,
and a simulator pass confirming the tab order + `snappet://clips` selecting the tab. **Device-pending:**
the carousel paging, the HR scorebug + climb/exercise-name overlays, and the three ⋯ actions need real
Photos assets + a captured HR series (a fresh-store sim shows only the empty state). **Tap-to-play
(prompt 83):** tapping a poster now opens Recap's fullscreen `PagedMediaViewer` at that clip (real
AVPlayer playback, same HR overlay, presented without Share) — the viewer was decoupled from `FeedCard`
(optional `card` + explicit `restHR`) so Recap is unchanged; the tap→play path itself is device-owed.
**Inline-render plan (2026-06-22, stacked PRs):** the inline auto-clip hero was dropped in Recap R12
(black box in the scrolling card) → the plan is *tap-to-play inline* (not autoplay-on-scroll). **Phase 0
(prompt 84):** `ClipHROverlay` is now the single source of truth mapping a clip → its HR overlay +
video-playhead `fraction`, and the fullscreen viewer's scorebug goes **live** (BPM + chart dot track the
video, the editor's behaviour). **Phase 1 (prompt 85):** tapping a video poster now plays it **inline**
in the carousel (replacing the fullscreen pop-up), live HR riding the same `fraction`. One player engine
(`ClipMediaSurface`) backs both the inline poster and the fullscreen viewer (one `AVPlayerLayer`
lifecycle); single-active is tap-driven (`PlayingClipRef`, last-tapped-wins), **not** scroll-driven (the
dropped-R12 black-box lesson). The inline render is the R12 risk → **must be device-verified**. **Explore
grid (prompt 86):** a nav-bar `square.grid.3x3` button opens an IG-style grid (`ClipsGridView`) of all post
covers; tapping one scrolls the feed to that post — derive-on-read over the same composer, no new store.
**Share-a-clip (prompt 87):** a ⋯ "Share clip" exports the centered clip's raw video
(`ClipShareService`, passthrough) to the system `ShareSheet`; the overlay-burned share stays ⋯ → Edit →
Studio. **Reactions (prompt 88):** a ❤️ favorite per post (`ClipReactionStore`, UserDefaults — no new
`@Model`); a heart button in the header toggles it. **WYSIWYG feed-HR (prompt 89):** the poster now
renders the session's SAVED Studio HR tile (`StudioProject.hrOverlay?.tile` via `@Query`, so a Studio
edit re-renders the feed) instead of the fixed scorebug, falling back when none/empty — opt-in WYSIWYG
for the feed (Recap viewer stays the house style). **Autoplay-on-scroll (prompt 90):** opt-in (default
OFF, nav-bar toggle), muted, suppressed under Reduce Motion / Low Power — the ≥70%-on-screen card plays
its clip muted (a per-card `.onScrollVisibilityChange`, NOT the R12 scroll-center coordinator); tap to
unmute; reuses the proven `ClipMediaSurface`. **The inline render under scroll is THE R12 risk → must be
device-verified before defaulting ON.** All of the Clips inline-render + follow-up plan (#1 grid/share/
reactions, #2 WYSIWYG, #3 autoplay) is now built; only a favorites filter remains optional. **No HR on
photos (prompt 105):** the live HR scorebug now renders on **videos only** — a captured photo is a single
instant (no playhead; AVG/PEAK would be over a synthetic 6 s window it never spanned), so it shows the
name tag only. Gated at the one `ClipHROverlay.make` mapping (returns `nil` for `kind != "video"`), so the
feed poster AND the fullscreen viewer drop it consistently; the small peak-BPM grid-thumbnail badge is
unchanged.

🟢 **Record a clip while logging a timed set/attempt (2026-06-23, prompt 98).** iOS. Closes the in-app
capture gap on the timed-effort FOCUS covers: a reusable **`RecordClipButton`** opens an in-app camera
(**`VideoRecorder`** — a thin `UIImagePickerController(.camera, .video)`, the recording analogue of
`MediaPicker`) **over** `TimedSetCover` (the explicit ask) and `TimedAttemptCover` (the climb parallel).
Because the cover's stopwatch is wall-clock-backed, presenting the recorder keeps the set timer running, so
finishing a recording drops the user **back on the still-running set**. Each recording is saved to the
user's own Photos library immediately (`MediaLibraryService.saveRecording`, **read-write** so the clip is
readable back for thumbnails/feed/Studio — so it's never lost even if the set isn't logged) and queued as a
plain `RecordedClip`; the cover hands the clips up at commit
(STOP & LOG / the outcome commit / the climb cover's never-drop `onDisappear`), and
`FreeformPlayerView.attachRecordedClips` files them as **`.manual` `SessionMedia`** on the just-logged
set/attempt (index captured before `appendLog`, **upsert** so an auto-discovery race can't unpin it) through
the pure, tested `SessionMediaService.candidate(for:)` — so the clip shows under that set's `SetMediaStrip`
and rides the existing Studio/reel/Clips paths. The covers stay SwiftData-free; `saveVideoToPhotos` now
returns the new asset id (a `MutableBox` carries it out of `performChanges`). Added
`NSMicrophoneUsageDescription`; KG node + edges added. **Verified (2026-06-23, macOS Xcode 26.5 + a physical
iPhone 13 Pro Max "MrRobot", iOS 26.5):** full `SnappetTests` + `TimedStrengthSetTests` green on the iPhone 17
Pro sim (incl. `RecordedClipAttachTests` + the sim no-camera guard); **on device**, "Record a clip" opens the
camera and records, then returns to the still-running set. The macOS/device gate caught a real crash the Linux
author couldn't: configuring the throwing `UIImagePickerController` camera-only setters
(`cameraCaptureMode`/`videoQuality`) on a not-yet-ready camera session `SIGABRT`-ed the app — fixed by recording
via `mediaTypes=[movie]` only, forcing `isAvailable=false` on the Simulator, and requesting camera/mic
authorization before presenting (see `decisions.md`). The structured interval runner is a deliberate follow-up.

🟡 **Kilter UX-feedback fixes — connection, filters, size memory, compact rail (2026-07-02,
kilter-ux-feedback prompts 01–04).** iOS. A real-user test of the Kilter mini-app reported four issues,
verbatim: connecting hard to see · filtering not obvious · "resets board to 12x14" · the recent-climbs rail
eats the list. All four were wireframed first (`docs/ux-research/kilter-ux-feedback/wireframes.html`,
approved before implementation), then fixed: **(01)** new `KilterSizeMemory` — a per-layout
`UserDefaults` size map behind the global `kilter.productSizeId`, with a pure
`choose(remembered:current:available:)` rule that leaves the selection alone while the catalog is
unreadable, restores each layout's own size, and only falls back to the default when the size truly isn't
offered (surfaced via a transient notice); root + Settings share the rule, `applyRestore` mirrors P1 board
restores into the map. **(02)** the root's idle session slot is now a **board + session strip** (status
dot + words + Connect/Cancel/Settings beside Start session; simulator collapses to the old pitch), the
active session bar names the recognized board, and the climb detail gets a **glass status pill on the
board render** (connect / cancel / re-send by state). **(03)** the ~200 pt full-card re-light rail is a
**single-line chip strip** (dot + name opens the climb, ⚡ re-lights with an honest confirm notice; All ›
→ the unchanged On the Board timeline). **(04)** search is always visible, the toolbar funnel became a
badged leading **Filters chip**, Layout+Size merged into one **Board** chip, Min/Max became one
**Grade-range** chip opening a two-thumb slider (`KilterGradeRange`, pure snap/clamp rules), and both
sheets apply through a live "Show N climbs" count; the Filters sheet gained a "Show only" (All/Saved/Mine)
segment bound to the same state as the pinned chips. New pure tests: `KilterSizeMemoryTests` (incl. the
reported regression as a round-trip) + `KilterGradeRangeTests`. KG nodes/edges updated
(kilter-size-memory, kilter-grade-range; catalog/detail/filters rewritten). **Device-pending:** authored
on a Linux box — type-check + `SnappetTests`/UITests need macOS/Xcode; the BLE strip/pill transitions and
a real re-light need a physical board. Android mirror is a follow-up (iOS is the lead platform).

🟡 **Racket recording core (2026-11-06, prompt 244 — issue #438 step 1).** iOS. Builds on racket sports (prompt
203). Each match and drill now chooses how it's filmed in setup (game / block by block · everything · don't film),
defaulted from Settings → Workout → Racket recording (mode per match / drill, quality, rest, auto-start, countdown,
"Still playing?" per mode). Picking a drill goes through a plan step (blocks × length, recording, rest, auto-start,
countdown). "Record everything" checks storage, then records a whole match (marks, Stop and split → a saved
placeholder until step 3) or a whole drill (camera → countdown → block ring → rest → review), saved to Photos in
10-minute parts; drill blocks are logged from the timers and marked as time ranges on the one recording
(`SessionExercise.racketRecordingLog`). Interruptions resume as a new part (call / app left) or stop (storage full /
too hot), with End routed by mode; "Still playing?" uses the configured threshold. The state machine is pure
(`RacketRecording.swift`, `RacketRecordingTests`); capture is `Services/RacketRecorder.swift`. UI tests run the flows with
the fake camera. **Device-pending:** real long recordings, part boundaries in Photos, calls / backgrounding, storage-full
and thermal stops. Next (#438): Watch scoring (step 2), then videos / tagging / split (step 3).

🟡 **Racket Watch scoring (2026-11-06, prompt 245 — issue #438 step 2).** watchOS + iOS. A racket match or drill on
the phone is mirrored on the Apple Watch: Start block 1? / Start game N?; a game-by-game match scored point by point
(+1 per side, Undo, "Set 1 · Games 4–3", "40 – 30"), End game logs it "from Watch" (counts, confirm later) and runs a
break ring, Hold to end match; a whole-match recording gets Mark / New game / Break starts / +1 / Stop and split; a
drill gets the countdown, block and rest rings (pause, +30 s, +1 min, skip, finish); Still playing? with the
configured threshold; and a notice when recording stops (storage, heat, no answer, a call). The phone owns all state
and sends snapshots; the Watch sends taps (`Shared/RacketWatchMessage.swift`, `Shared/RacketLiveScore.swift`), mapped
by the pure `RacketWatchBridge.swift` and sent by `Services/RacketWatchRelay.swift`. Tests: `RacketWatchTests`.
**Device-pending:** everything over a real iPhone + Apple Watch pair (delivery, latency, wake-ups, haptics). Next
(#438): videos / tagging / split (step 3).

🟡 **Racket videos, player, manual tagging and split (2026-11-07, prompt 246 — issue #438 step 3).** iOS. Stop and split
on a whole-match recording now opens the split prompt (replacing step 1's placeholder): a proposal from New game / Break
marks and Watch first points (warmup, games, breaks, an unsure stretch, not play) → Review → Fix one part (edges, kind,
extra game / practice, split, merge) → Match to your games (Watch scores matched by time; missing games logged "Score
unconfirmed", Enter the score) → Split saved. Parts are time ranges on the original; "Delete the long original" saves
each part to Photos first, then deletes (confirmed); "Keep rallies only" does the same for marked rallies across matches
and drills; a missing original offers iCloud download / Photos / keep stats. Your videos (match page, recap, session
detail) lists parts with Play / Mark rallies / See your tags / Edit score; drills list their block parts. The player
plays a part across Photos parts (Original / Analyzed with your tags, rallies only, 0.5×, export a rally or the part).
Rallies are marked by hand (Mark start / end, Fix) and tagged (winner, per-sport ending, doubles last shot) → TagDone →
"From your tags"; tags count in the dashboard and recap. No model yet: every screen says rally finding isn't available
(seam `RacketRallyFinding` for step 5). Pure: `RacketVideoSplit.swift`, `RacketRallyTags.swift` (`RacketVideoSplitTests`,
`RacketRallyTagsTests`); edge: `Services/RacketVideoLibrary.swift`; UI: `RacketVideosUITests` (seed
`-uiTestSeedRacketVideos`). **Device-pending:** Photos playback / export / delete, iCloud, long recordings. Next (#438):
the AI round trip (step 4).

🟡 **Racket round trip with another AI app (2026-11-07, prompt 247 — issue #438 step 4).** iOS. Each part / drill block
in Your videos offers "Another AI app": AISend (privacy note, rallies only / whole part smaller / original, the prompt →
AIPrompt, ChatGPT / Gemini / Claude frames only / Other apps, a permission switch every time) exports the part (or up to
40 stills), copies the prompt and opens the system share sheet — Snappet makes no network call and holds no key.
"Bring results back" (AIImport) reads a pasted reply or a chosen file tolerantly (JSON in fences / prose / JSON5, key
aliases, mm:ss, or a pasted table), says what it read and skipped and why, maps unknown endings ("Count it as Out" /
"Leave them out") and your side; then either "Add as suggestions" (dashed on the Analyzed timeline, labelled, not
counted) or AICompare against your tags (per item, "Use <app> for all" never touching your own tags) → Analyzed.
Accepted items carry "from <app>" provenance and count in history ("From your tags, 5 of 7 · 2 accepted from ChatGPT").
Pure: `RacketAIRoundTrip.swift` (`RacketAIRoundTripTests`); screens: `RacketAIViews.swift`; UI: `RacketAIUITests`.
**Device-pending:** sharing to real AI apps, their replies, Claude stills, share-in (no share extension yet). Next
(#438): model hooks (step 5).

🟡 **Racket model hooks (2026-11-07, prompt 248 — issue #438 step 5).** iOS. A per-sport capability registry (every sport
on Snappet's placeholder model, every feature shown "✓ Available" with its "Without it" line; Preview a sport with no
model) and a `RallyModel` seam (versioned model info, input requirement, async cancellable scan with progress → rallies
with times and confidence). The placeholder is vision only: a pure rule over a per-frame motion signal read with
AVAssetReader (`Services/RacketMotionReader.swift`), anchored by Watch point taps (now marked on the recording). Your
videos is FindRallies: Find rallies / Re-scan… → Analyzing (progress, time left, Stop / Resume, Do it later, pauses when
leaving the app or too hot, waits for a charger when asked) → the game summary → Check N unsure → TagDone; ChooseModel,
ModelCompare, AnalysisSettings ("After a session", default Ask me). Guesses show as "Snappet guess" (unsure dashed),
never replace your rallies, and count in history only once confirmed; AICompare compares the app with Snappet's guesses.
Pure: `RacketModelHooks.swift` (`RacketModelHooksTests`); screens: `RacketModelViews.swift`; queue:
`Services/RacketScanCenter.swift`; UI: `RacketModelUITests` (synthetic signal). **Device-pending:** scan speed, thermal
state, accuracy on real footage, background behaviour. Next (#438): live tracking (step 6) after a thermal test.

🟡 **Racket wireframe parity (2026-11-11 → 13, prompts 249–252 — issue #438).** iOS + watchOS. Every racket board is
built, or keeps its element in place with "Not available yet" (court check, live tracking, shot count / types, endings,
ball path). The last batch (prompt 252) adds pickleball traditional side-out scoring (PbScoring, the "4–2–1" call,
PbSideOut, the Watch's "We won / They won"), tennis No-ad, TnServe / PdWall / SqLet from the tag sheet, each sport's tag
score line, and doubles serve lines that name your server. Pure: `RacketSportRules.swift` (`RacketSportRulesTests`),
`Shared/RacketLiveScore.swift`. **Device-pending:** the Watch's side-out taps on a real wrist.

🟡 **Racket player, Watch mode (2026-11-14, prompt 253 — issue #448 part 1).** iOS. Play opens a full-screen,
Photos-style player: the video with a score pill and a thin progress line of rally segments; a tap toggles the controls
(Share, Edit, a filmstrip of real frames with rally bands under a fixed centre playhead, play/pause, mute, previous /
next rally, speed); double-tap ±10 s, hold for 2×, pinch to zoom; Loop this rally and Rallies only in the speed menu;
no-rallies, opening (iCloud), missing, end-of-game, letterbox and landscape states. Edit is a menu over today's
timeline / score / analysis surfaces until Edit mode (next job). Pure: `RacketPlayerWatch.swift`
(`RacketPlayerWatchTests`); screen: `RacketWatchPlayerViews.swift`; UI: `RacketPlayerUITests`. **Device-pending:**
real Photos video, iCloud download, gestures and haptics in the hand, rotation, VoiceOver. **Deferred:** "Choose it
again from Photos" (relink), shown disabled and labelled "Not available yet".

🟡 **Racket player, Edit mode and Share (2026-11-14, prompt 254 — issue #448 part 1).** iOS. Edit (from the player) is
Photos' video Edit mode: video, transport with frame steps, a ruler and a pinch-zoom filmstrip under a fixed playhead;
tabs Rallies (select, trim with nudges, tag with the sport's rules, Shots, Split, Merge next, Not a rally, + Rally while
playing, Find rallies in place, the rally list), Looks (five presets for playback and shares; this video / whole match /
always; hold for the original) and Score; Cancel / Undo / Redo / Done over a pure working copy. Share makes a new copy
(this rally / rallies only / whole game, look, labels, speed) with progress and cancel. Pure: `RacketEditSession.swift`
(`RacketEditSessionTests`); screens `RacketEditViews.swift`, `RacketShareViews.swift`; renderer
`Services/RacketLookRenderer.swift`; UI `RacketEditUITests`. **Device-pending:** looks on real footage, the shared copy's
look / labels / speed (the simulator only passes through), haptic ticks, VoiceOver.

🟡 **Racket pro camera, before recording (2026-11-14, prompt 255 — issue #448 part 2).** iOS. "Set up camera" on a
match opens Apple Camera's layout in place of the camera check and Warmup: a status pill (ready · recording time at this
quality · battery) and the quality label; lens buttons for only the lenses the phone has, the zoom dial (drag across the
lenses) and pinch, zoom continuous across lenses on the virtual multi-camera device; tap to focus and expose with a
brightness slider, touch and hold for AE/AF lock; the Video quality page (HD/4K × 30/60, only supported formats, time and
GB per hour, heat notes, Use for every match); mode strip Game by game / Everything; thumbnail → Your videos; Options
(Grid / Level / Court guide overlays, who serves, while playing show, the Watch, live tracking "Not available yet", Looks,
Compare quality); a preview-only Looks strip whose pick becomes the match's playback look; the no-access state. Zoom, lens,
lock and quality carry into the recording (the same camera for game by game; a carried `RacketCameraSetup` for record
everything). Pure: `RacketProCamera.swift` (`RacketProCameraTests`); screens `RacketProCameraViews.swift`; edge
`Services/RacketRecorder.swift`, `Services/RacketLevelMeter.swift`; UI `RacketProCameraUITests`. Drills keep the old
camera check until the next job. **Device-pending:** see the prompt 255 entry in `decisions.md` for what the phone run
verified.

🟡 **Racket pro camera, while recording (2026-11-14, prompt 256 — issue #448 part 2).** iOS. Every recording screen
(game by game, record everything, a drill block) records on the camera from prompt 255: game and score, a red timer, the
quality locked; lenses, zoom, focus and AE/AF lock keep working; DIM / CAMERA / STATS; Tag · stop square · Mark. One tap
on stop opens the score sheet, whose "That was a mistake, keep playing game 1" returns to the same game. The break, record
everything's "New game starts" and a drill block's timer sit on the camera; warm, too hot, interrupted, low space /
battery / Watch off each show one banner or stop card; the camera lays out sideways. Drills now use the camera before
block 1 too. Pure: `RacketProCameraRecording.swift` (`RacketProCameraRecordingTests`); `RacketProCameraLive.swift`; UI
`RacketProCameraRecordingUITests`. **Device-pending:** everything that needs the real camera (see `decisions.md`).

🟡 **Racket rally video controls (2026-11-15, prompt 257 — device feedback).** iOS. The rally video on the tag sheet
(and its serve / wall / let sheets, Shots, Fix) takes the picture's own shape — full width, capped so "Who won" stays on
the first screen — with the Watch player's controls: tap to play / pause, Replay, 1× · 0.5× · 0.25×, a scrub bar over the
loop with the rally highlighted, −3 s / +3 s to widen it, full screen with pinch-zoom, and Rotate (a quarter turn kept on
the recording, honoured by every screen playing it; copies too since prompt 259). Pure: `RacketRallyVideoControls.swift`,
`RacketVideoTurn` (`RacketRallyVideoControlsTests`); views `RacketRallyVideoViews.swift`; UI `RacketRallyVideoUITests`.
**Device-pending:** the user's sideways clip turned upright on the phone; the cap on a real 6.1" sheet.

🟡 **Racket split timeouts (2026-11-15, prompt 258 — device feedback).** iOS. Play in "Fix one part" now plays the part
(from the playhead inside it, else from its start) in the picture-shaped video with tap / speed / full screen. A part can
be a **Timeout**: the game halves either side become one game (one score, one rally list, one Your videos row with its
played length); the player skips it, shared copies and the AI clip leave it out, Edit can't mark in it. Joining two
scored games asks first and keeps the sum as a suggested, unconfirmed score; later games renumber; changing it back gives
two games. "Change the split" reopens a saved split. Pure: `RacketSplitGroups.swift` (`RacketSplitTimeoutTests`, with a
randomised run); views `RacketSplitVideoViews.swift`, `RacketVideoViews.swift`; UI `RacketSplitTimeoutUITests`.

🟡 **Racket turn in copies, joined game's heart rate (2026-11-15, prompt 259).** iOS. Rotate now reaches shared copies
(every variant, with look and labels drawn upright), the videos "Delete the long original" / "Keep rallies only" save,
the clip and frames sent to another AI app, and thumbnails (filmstrips, look presets, the camera's thumbnail). Derived
videos are saved turned and the recording's turn is cleared when they replace the originals, so they're never turned
twice. A game joined across a timeout takes its heart rate from its real halves: the game sheet shades the timeout
("Timeout") and its averages, peak, zone time and HRV leave it out. Pure: `RacketVideoTurn.transform` / `renderSize`,
`RacketStats.joinedStretches` (`RacketTurnCopyTests`, `RacketJoinedGameHRTests`); UI
`RacketEditUITests.testShareTurnedRecording`. **Device-pending:** the re-encoded routes (look, labels, Analyzed
captions) on the phone; a real turned recording deleted to derived videos.

🟡 **Racket: edit a logged match later (2026-11-15, prompt 260).** iOS. "Edit match" on the recap's match row and in
Your videos (finished sessions) opens one draft: change / confirm / unknown a game's score, remove a game (with video:
keep it as an extra stretch or mark it not play — video and tags never deleted), add a game at a position, move games
(video games keep their video's order, with the reason when a move is off), link / unlink video, match details, and move
a no-video game to another match. Save repairs, validates and renumbers everything that points at a game (base, links,
game marks, photos / clips); Cancel changes nothing. The stop-sheet game now takes its video's length. Merging or
splitting matches is not built (one recording per match). Pure: `RacketMatchEditor.swift` (`RacketMatchEditorTests`,
3000 random sequences); views `RacketMatchEditViews.swift`; UI `RacketEditMatchUITests`. **Device-pending:** the user's
real match on the phone.

✅ **Racket screens on any finished session; removing the last exercise (2026-11-16, prompt 262).** iOS. A session with
a match or drill shows the racket card (Your videos, Edit match, Keep rallies only…, game heart rate) on its detail and
on the Finish summary whatever discipline dominates — after that discipline's own cards, never twice (was: only when
racket was dominant, so a match plus two lifts could not reach its videos or editor). Removing a finished session's
only exercise asks "Delete this session?" (Delete session / Cancel) and deletes through `SessionCascade`, leaving the
detail; photos and videos stay in Photos. Pure: `RacketRecapReach`, `SessionSetEditing.isLastExercise`
(`RacketRecapReachTests`); UI `RacketMixedSessionUITests` (seed `-uiTestRacketMixedSession strength|timed`).
🟡 **The live session never loses work silently (2026-11-16, prompt 263).** iOS. From the workout state-machine review:
Remove match / drill / exercise / climb in the live player asks (a recorded one says its split, rallies and tags go and
the video stays in Photos); Finish with no completed set but a recording, photos / videos or logged sets asks Save
session / Discard / Cancel instead of deleting, and the Finish intent / `snappet://finish` link saves it; that link
while a racket recording, drill or game screen is open finishes nothing and the screen says why; the history drawer's
delete on a racket game goes through Edit match's logic (a game with video can't be swiped away, with the reason), and
drills keep their block marks right; one recording per entry ("Record everything" off with its reason once something
was recorded; a record-everything drill continues its log); a recording left open by an app kill is closed at its last
saved part. Pure: `LiveSessionSafety.swift` (`LiveSessionSafetyTests`); `RacketLiveCovers.swift`; UI
`LiveSessionSafetyUITests`. **Device-pending:** the crash recovery and the finish link with real Photos parts.
🟡 **Heart-rate source ownership (2026-11-16, prompt 264).** iOS + watchOS. From the workout state-machine review: End
on the Watch now reaches the phone (new wire kind `ended`); the phone session keeps running, drops the frozen bpm and the
player says "Watch ended" (Keep going, then a small chip). A gym session can't start while a Kilter board session is live
("A board session is running"; the board session is untouched). The heart-rate source picker is locked while any session
is live, with the reason. Pure: `HeartRateOwnership.swift` (`HeartRateOwnershipTests`); UI `HeartRateOwnershipUITests`
(seed `-uiTestWatchEnded`). **Device-pending:** End on a real Watch reaching a real phone.
🟡 **Five broken links and stale states in the workout tracker (2026-11-16, prompt 265).** iOS + watchOS + widget.
From the workout state-machine review: a racket face left on the Watch by a phone app kill goes away (the phone clears
it at launch and when a session ends, answers a tap for a match it no longer shows, and the Watch leaves on its own 15 s
after an unanswered tap); deleting a session stops its rally scans without writing to it; Start on a planned session
while a workout runs asks (Go to running workout / Cancel) and keeps the plan; a reminder's Start now for a deleted or
empty routine says so and lands on the dashboard; tapping the workout Live Activity opens the running workout's player
(never over an open player or racket recording screen). Pure: `WorkoutBrokenLinks.swift`,
`Shared/RacketWatchFreshness.swift` (`WorkoutBrokenLinksTests`); UI `WorkoutBrokenLinksUITests`. **Device-pending:** the
Watch behaviour and a real Live Activity tap.

🟡 **Timed sets: a full-screen timer, pause, and a spoken "Time's up" (2026-12-22, prompt 342).** A simple timed
exercise's page has **Start timer**: a full-screen ring timer with Pause / Resume and Stop & log. A count-down that
runs out logs the set and a voice says "Time's up. Next up, …" (Workout Settings → Timers; on by default). A routine
block's hold target now reaches the session. "Add set" keeps the half-height sheet for typing a time. Pure:
`HoldTimer.swift`, `TimerCue.swift` (`HoldTimerTests`, `TimerCueTests`); `Services/SpokenCueService.swift`;
`HoldTimerCover.swift`. **Device-pending:** the voice over real music, and the timer with the phone locked.

🟡 **Routine focus mode, and Order & sets (2026-12-22, prompt 343).** A routine opens in **focus mode**: one drill
fills the screen (its ring timer inline for a timed drill), with no rail of exercise tabs, dock, shelf or ledger;
"Normal view" returns to the pager and the nav's focus button goes back. Focus mode runs the prescribed rests and
moves to the next drill by itself (Workout Settings → Routines; on by default). **Order & sets** — one list with
↑ ↓ and − / + — on a routine's detail and in a running session (which also updates the saved routine by default).
Pure: `RoutineFocus.swift`, `RoutineQuickEdit.swift` (`RoutineFocusTests`, `RoutineQuickEditTests`); UI
`WorkoutRoutineFocusUITests`. **Device-pending:** a whole routine played hands-off on a phone.

🟡 **Progressive sets (2026-12-22, prompt 344).** A routine block can **ramp** its sets to the target (warm-up →
build → top set: 4 sets to 40 lb seed 20 / 30 / 35 / 40; a ramped hold counts down from its share). After a routine
session the finish screen's **Next time** card suggests the next step for each target that was met ("Go to 0:35" /
"0:40" / "Keep 0:30"; a weight goes up one ± step) and lists the ones that stay; only a tap changes the routine.
Pure: `SetProgression.swift` (`SetProgressionTests`); `NextTimeCard.swift`. **Device-pending:** a real session.

🟡 **A note after each session (2026-12-22, prompt 345).** The finish screen asks **How did it go?**: tap
**Record** and talk (speech becomes text on the device; no audio is kept) or type. The note is kept with the session
(`WorkoutSession.feedbackText`, in backups), shown on the session's detail, and listed per routine under **Session
notes** on the routine's page, where **Share** gives all of them as plain text (for an AI assistant, Notes, a
message). Pure: `SessionFeedback.swift`; `Services/SpeechDictation.swift`. **Device-pending:** dictation itself.

🟡 **Record while timing (2026-12-25, prompt 350).** On a timed drill **Record a set** runs the set's timer on
the camera: the count-down (or count-up) starts with the recording and shows over the preview; at zero the
recording stops, one set is logged with its clip, and the voice speaks after (`RecordedSetTimer`). Switches: the
camera tray's "Stop recording when the timer ends" and Workout Settings → Timers → "Record a set times it".
Unit-tested and driven on the simulator's stand-in camera; a real recording has not been checked on a phone.

🟡 **Three fixes from the first phone test (2026-12-25, prompts 347–349).** In focus mode the rest ring is the
size of the hold timer's (`RestRing`), and every drill but a racket one has **Record a set** under it (the
pager's `RecordClipButton`; it waits while the inline timer has a run). Workout Settings → Timers has **Voice**,
**Speed** and **Play a sample** for the spoken line (`CueVoice`, applied by `SpokenCueService`). Unit-tested;
not yet heard or filmed on a phone.

🟡 **A ready-made test routine in debug builds (2026-12-24, prompt 346).** A debug build adds a routine called
**Phone test** to the owner's routines, once per install (`PhoneTestRoutine`, all `#if DEBUG`; never in a release
build, never on a test launch). It is set up for the phone checklist
(`docs/testing/routine-play-upgrades-checklist.md`), which now asks only for what a phone can tell. It changes no
other routine, and a deleted copy stays deleted.

## License

TBD.
