# Routine play upgrades: one-sitting test checklist

Branch: `feat/routine-play-upgrades` (off `main`). Prompts 342–345. About 20 minutes on an iPhone.

Use a **real iPhone** if you can: the spoken cue is easiest to judge by ear, and dictation needs a microphone
and the on-device speech model (the simulator may say dictation isn't available; typing still works there).
Turn the ringer on and the volume up.

## 0. Build

```
git fetch origin && git checkout feat/routine-play-upgrades
cd ios/App && xcodegen generate && open Snappet.xcodeproj
```

Run the `Snappet` scheme on your iPhone (or an iOS 18+ simulator). Installing over your current build keeps
your data; the three new stored fields are additive.

## 1. Set up a short routine (also tests "Order & sets")

1. Apps → Gym Tracker → **Routines** → **5-Minute Mobility**.
2. **Edit** → **Cat stretch** → *Hold (sec)* = **10** → back.
3. Still in Edit → **World's Greatest Stretch** → *Hold (sec)* = **20** → turn on **Ramp up to this hold** →
   back → **Save**.
   - [ ] The block's line on the routine page ends with "· ramp".
4. On the routine page tap **Order & sets** (in the blocks header).
5. Move **Arm circles** up to second place (↑ twice) and take **Hamstring stretch** down to **1** set (−).
   **Save**.
   - [ ] The routine page shows the new order, and the header's set count dropped by one.
6. Open **Order & sets** again.
   - [ ] The order and the count are as you left them. **Cancel**.

## 2. Settings

7. Back on the Gym Tracker home, tap the **gear**.
   - [ ] Under *Routines*: **Open routines in focus mode** is on.
   - [ ] Under *Timers*: **Speak when a timer ends** is on.

## 3. Focus mode, the full-screen timer, pause, and the voice

8. Routines → 5-Minute Mobility → **Start Workout**.
   - [ ] It opens in focus mode: one drill fills the screen, with no row of exercise chips, no dock and no tab
         bar. The top reads **Normal view** · elapsed time · **Finish**; then "Drill 1 of 4" and **Cat stretch**.
   - [ ] The bottom reads "Then: Arm circles".
   - [ ] The timer is a large ring showing **0:10**.
9. Tap **Start**. At about 0:05 tap **Pause**.
   - [ ] The time stops and the button reads **Resume**. Wait a few seconds: it does not move.
10. Tap **Resume** and let it reach zero.
    - [ ] You hear a voice: **"Time's up. Next up, Arm circles."** (music from another app ducks, then comes back).
    - [ ] The set is logged without a tap, and after any rest the screen moves on to **Arm circles**
          ("Drill 2 of 4"). If a rest ran, the voice says "Rest over. Arm circles." when it ends.
11. On Arm circles (1:00) tap **Start**, and after a few seconds tap **Normal view**.
    - [ ] It asks "The timer is still running". Choose **Keep timing**, then tap **Stop & log**.
    - [ ] The set is logged with the seconds you did. There is no voice (it speaks only when a count-down
          reaches zero).
12. Now **World's Greatest Stretch** (the ramped one).
    - [ ] The set line reads "Set 1 of 2 · Warm-up · 0:15 of 0:20" and the ring starts at **0:15**.
13. Tap **Start** and let it finish.
    - [ ] Voice: **"Time's up. Next up, set 2 of 2."**
    - [ ] The next set reads "Set 2 of 2 · Top set · 0:20" and counts down from **0:20**. Let it finish too
          ("Time's up. Next up, Hamstring stretch.").

## 4. Switching to the normal view and back, and editing while playing

14. On Hamstring stretch tap **Normal view**.
    - [ ] The usual session screen is back, on the same drill, with the chips and the dock.
15. Tap **Start timer**.
    - [ ] A full-screen timer opens (not the half-height sheet). **Close** it without starting.
    - [ ] **Add set** still opens the old half-height sheet, if you prefer typing a time. Close it.
16. Tap the **focus** button (the scope icon in the top bar).
    - [ ] Focus mode is back on Hamstring stretch.
17. Tap **Order & sets** at the bottom. Give Hamstring stretch **2** sets. Turn **Also update
    "5-Minute Mobility"** off (it is on by default). **Save**.
    - [ ] The drill now shows 2 planned sets, for this session only.
18. Do one set (Start → **Stop & log** after a few seconds), then tap **Finish**.

## 5. "Next time" (progression is suggested, never applied by itself)

19. On the finish screen find the **Next time** card.
    - [ ] **Cat stretch**: "You held 0:10." with **Go to 0:15** · **0:20** · **Keep 0:10**.
    - [ ] **World's Greatest Stretch**: "Your top set reached 0:20." with **Go to 0:25** · **0:30** · **Keep 0:20**.
    - [ ] **Arm circles**: "Stay at 1:00: the set stopped short of it." and no button.
    - [ ] **Hamstring stretch**: "Stay at 0:30: 0 of 2 sets got there." and no button.
20. Tap **Go to 0:15** on Cat stretch. Leave World's Greatest Stretch unanswered.
    - [ ] Cat stretch reads "Next time: 0:15".

## 6. The session note, by voice

21. On the same screen find **How did it go?** and tap **Record**.
    - [ ] The first time, iOS asks for **Speech Recognition** and **Microphone**. Allow both.
    - [ ] The status reads "Listening. Tap Stop when you're done."
22. Say a sentence or two.
    - [ ] The words appear in the box while you talk.
    - [ ] Pause for three seconds in the middle, then go on: the words before the pause are still there.
23. Tap **Stop** right after your last word (it reads "Finishing…" for a moment, and the last word is there).
    Then type a few more words by hand. Tap **Record** again, say one more sentence, **Stop**.
    - [ ] The second take is added after what was there. The status reads "Saved with this session."
24. Tap **Done**.

## 7. What was kept

25. Routines → 5-Minute Mobility.
    - [ ] Cat stretch now reads **1 × 15s**. World's Greatest Stretch is still 20s (you didn't answer).
    - [ ] Hamstring stretch still has **1** set in the routine (the 2 was for that session only).
    - [ ] A **Session notes · 1** section shows today's note.
26. Tap **Share** in that section.
    - [ ] The share sheet offers plain text: a heading, the date, minutes and sets, then your note. This is
          the text to paste into an AI chat.
27. Open the finished session from the Gym Tracker's **History** tab.
    - [ ] It shows **Your note** with the same text.

## 8. Switches off

28. Gear → turn **Speak when a timer ends** off. Start the routine, run Cat stretch to zero.
    - [ ] No voice; the set is still logged. (Discard the workout afterwards.)
29. Gear → turn **Open routines in focus mode** off. Start the routine.
    - [ ] It opens on the normal session screen; the focus button still switches to focus mode. Discard.
30. Turn both back on if you like them.

## 9. Weights (2 minutes, optional)

31. Any routine with a strength block: **Edit** → the block → weight **40**, sets **4** → turn on **Ramp up to
    this weight** → Save. Start it.
    - [ ] The four sets are offered at **20, 30, 35, 40** (with a 5 lb step), labelled Warm-up, Build, Build,
          Top set.
32. Log all four (the last at 40 for the block's reps) and finish.
    - [ ] Next time offers **Go to 45 lb** (one of your ± steps) and shows your best so far.

## 10. A Quick Session (30 seconds)

33. Quick Session → add a **Timed exercise** → **Free hold** → **Start timer**.
    - [ ] The full-screen timer counts up; Pause, Resume and **Stop & log** work.

## What the automated tests covered (Dec 24, commit ea4143e)

On GitHub's Mac build machines, in the iOS simulator:

- The app builds with the review fixes, and all 4,220 unit tests pass (12 skipped by design). That includes
  the logic tests for the timer, the spoken line's wording and when it is still said, focus mode, Order &
  sets, progression, session notes and how a dictated take is pieced together, and a backup and restore of a
  session note.
- UI tests drive these on the simulator and pass: the full-screen timer with Pause, Resume and Stop & log; a
  routine opening in focus mode, Normal view and back; leaving a drill while its timer runs (it asks, and
  logs the run); Order & sets on a routine; a typed session note that shows on the session's page.
- Across the whole UI suite, 311 tests pass and none fail; 35 are skipped by design on a simulator. Seven of
  the eight groups ran on Dec 23 on the commit before the review fixes; the eighth, and every test of these
  screens, ran on Dec 24 with the fixes.
- An independent code review on Dec 24 found 9 issues and no blocker. Eight are fixed here. Open: nothing is
  said at zero while the phone is locked (that needs a notification).

## What has not been tried yet

- Nothing was run on a phone before you.
- The voice line and dictation were never heard or spoken to by anyone: they need your ears and your voice.
  No test listens to the speaker or talks into the microphone.
- The count-down reaching zero by itself, the ramp's numbers on screen and the Next time card are covered by
  logic tests only, not by a UI test.
- The Live Activity and the lock screen were not changed and not rechecked.

## Left out on purpose

- The next set does not start by itself; you tap Start each time.
- The voice speaks while Snappet is on screen (the screen is kept awake while a timer runs). With the phone
  locked or another app in front nothing is said; the set is logged, in full, when you come back.
- A ramp is not carried in a routine's QR code.
- The note is written on the finish screen only; the session's page shows it read-only.
- Before a public release: the privacy policy does not mention the microphone or speech recognition.
