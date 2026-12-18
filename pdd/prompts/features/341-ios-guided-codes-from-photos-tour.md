# Prompt: a guided phone check of Kilter's and Household's codes from Photos

**File**: pdd/prompts/features/341-ios-guided-codes-from-photos-tour.md
**Created**: 2026-12-17
**Project type**: Native iOS device test (Swift / XCUITest) — code lands in this repo.
**Chain**: follow-up to prompts 336 / 338 (the third guided tour and its fixes), 339 (read-back and canned-scan
tests for Kilter and Household) and 340 (Choose from Photos in Household's join scanner)
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
(2026-12-13 prompts 336 and 338, 2026-12-14 prompts 339 and 340)

## Goal

Prompts 339 and 340 left two checks for a phone: a climb's code and an invite's code, each read from a picture
through its scanner's "Choose from Photos" (the simulator tests reach the button, not the system picker). The
owner asked that the test runs them (2026-12-17). A fourth guided tour does it the way the third did its stop
4: the test drives the app to the picker and holds, the person taps one picture and answers yes or no.

## Context the implementer needs

- `StudioDeviceSeedTestCase` and the tour plumbing in `StudioPhotosDeviceUITests` (`startTour`, `runs`,
  `hold`, `check`, `finishTour`, `openModule`, the go files, `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM`).
- The seed's code photo (prompt 336) and its clean-up rule (prompt 338): a recorded asset is deleted when it
  was made in the last day, or reads as the seed's own code (`isTheSeedsCode`).
- The test never takes a picture of the photo picker and taps nothing in it (the person's library).
- A test launch has no Kilter catalog: a scanned climb lands on "Climb not in your catalog", which names it.
- Household's join question needs nobody listening; Join itself does, and is not tapped.

## Approach

1. **Seed, `-uiTestStudioDeviceCodes`** (with the seed argument): ONLY two pictures, no videos, no session.
   Each is the app's own `QRCodeImage` of what that share sheet draws (`CodeKind.text`: Kilter the https form
   of `codePhotoClimb`; Household `codePhotoInvite.url`), with a caption above the code ("KILTER test code",
   "HOUSEHOLD test code") so the person can tell them apart. Reported as `kilter=<id>;household=<id>`,
   recorded as owned, deleted at the end like every seed asset. `isTheSeedsCode` accepts the three codes.
2. **Test, `StudioPhotosDeviceUITests/testGuidedCodesFromPhotosTour`**, two stops:
   1. Kilter → More → Scan QR code → Choose from Photos → hold → the alert names the picture's climb; OK.
   2. Household → Household → Join a household → Scan an invite code → Choose from Photos → hold →
      "Join Tour House?" with its Join button; the test closes the sheet; nothing is joined.
3. **Dry run on the simulator** (`TEST_RUNNER_SNAPPET_EYE_TOUR_DRY=1`): prompt 339's canned scans stand in for
   the picker, so the driving code is run before a phone sees it.

## Output

- `ios/App/Snappet/Features/WorkoutTracker/StudioDevicePhotosSeed.swift`
- `ios/App/SnappetUITests/StudioPhotosDeviceUITests.swift`
- `ios/App/SnappetTests/DeviceTourRulesTests.swift`
- `pdd/context/decisions.md`

No knowledge-graph change: nothing a person sees in the app changes (the seed is DEBUG-only, test store only).

## Acceptance criteria

- [ ] The two pictures read back as exactly their own code, parse in their own scanner, and are the seed's own
      for the clean-up; another climb's or invite's code is not. The routine's picture is unchanged.
- [ ] The dry run passes on the simulator.
- [ ] On the phone: both stops answered yes, the tour's own checks pass, the two pictures are deleted, and the
      person's data is the same before and after.

## Constraints

- Device run: the test store only; back up the real data first and compare after (the standing rule).
- The codes seed writes nothing but the two pictures.

## Run

```sh
TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1 TEST_RUNNER_SNAPPET_EYE_TOUR=1 xcodebuild test-without-building \
  -scheme SnappetDevice -destination 'id=<phone>' \
  -only-testing:SnappetUITests/StudioPhotosDeviceUITests/testGuidedCodesFromPhotosTour
# go on after each stop: push tmp/eyetour-go-<n> into the test runner's container (as in prompt 319f)
```

## Results

See the PR for the simulator run and the phone run.
