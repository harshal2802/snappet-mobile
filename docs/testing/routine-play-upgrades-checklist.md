# Routine play upgrades: the phone checklist

Branch: `feat/routine-play-upgrades` (off `main`). Prompts 342–346. About 8 minutes on an iPhone.

This list holds only what a real phone can tell: what you hear, what you say, and a few numbers on screen
that no simulator test reads. Everything a simulator test already does is under
[Covered automatically](#covered-automatically-you-dont-need-to-do-these).

## Before you start

```
git fetch origin && git checkout feat/routine-play-upgrades && git pull
cd ios/App && xcodegen generate && open Snappet.xcodeproj
```

Run the `Snappet` scheme on your iPhone (a debug build, which is what Xcode's Run makes). Installing over
your current build keeps your data. Turn the ringer on and the volume up. Music playing in another app is
a plus: you'll hear it duck under the voice.

**No routine to set up.** Open Apps → Gym Tracker → **Routines**: a routine called **Phone test** is at the
top of your own routines. A debug build adds it once, the first time you open the Gym Tracker. It changes
none of your routines. A TestFlight build never adds it.

| Drill | Plan | What it is there for |
| --- | --- | --- |
| Cat stretch | 0:10 × 1 | a short count-down to zero |
| World's Greatest Stretch | 0:20 × 2, ramped, 10 s rest | the ramp on the timer, "set 2 of 2", the rest-over line |
| Hamstring stretch | 0:30 × 1 | a set you stop early |
| Goblet squat | 4 × 5 at 40 lb, ramped | the ramp's weights |

## 1. By ear: the voice (about 3 minutes)

1. **Phone test** → **Start Workout**. It opens in focus mode on **Cat stretch**, "Drill 1 of 4", with a
   ring showing **0:10**.
2. Tap **Start** and let it reach zero.
   - [ ] A voice says **"Time's up. Next up, World's Greatest Stretch."** Music from another app ducks,
         then comes back.
   - [ ] The set is logged without a tap and the screen moves on to World's Greatest Stretch.
3. World's Greatest Stretch, the ramped one.
   - [ ] The set line reads "Set 1 of 2 · Warm-up · 0:15 of 0:20" and the ring starts at **0:15**.
4. Tap **Start** and let it finish.
   - [ ] Voice: **"Time's up. Next up, set 2 of 2."**
   - [ ] A 10-second rest runs, then the voice says **"Rest over. World's Greatest Stretch, set 2 of 2."**
   - [ ] The set line now reads "Set 2 of 2 · Top set · 0:20" and the ring starts at **0:20**.
5. Tap **Start** and let it finish.
   - [ ] Voice: **"Time's up. Next up, Hamstring stretch."** After the rest: **"Rest over. Hamstring stretch."**
6. Hamstring stretch (0:30): tap **Start**, and after about five seconds tap **Stop & log**.
   - [ ] The set is logged with the seconds you did, and there is **no voice** (it speaks only when a
         count-down reaches zero).

## 2. On screen: the ramp's weights (1 minute, no lifting needed)

7. Goblet squat. Log each of the four sets as it is offered.
   - [ ] The sets are offered at **20, 30, 35 and 40 lb**, labelled Warm-up, Build, Build, Top set. (That is
         with a 5 lb step. With another ± step in your settings the middle numbers snap to that step.)
8. Tap **Finish**.

## 3. On screen: Next time (1 minute)

9. On the finish screen find the **Next time** card.
   - [ ] **Cat stretch**: "You held 0:10." with **Go to 0:15** · **0:20** · **Keep 0:10**.
   - [ ] **World's Greatest Stretch**: "Your top set reached 0:20." with **Go to 0:25** · **0:30** · **Keep 0:20**.
   - [ ] **Goblet squat**: "Your top set reached 40 lb." with **Go to 45 lb** · **Keep 40 lb** (45 with a 5 lb step).
   - [ ] **Hamstring stretch**: "Stay at 0:30: the set stopped short of it." and no button.
10. Tap **Go to 0:15** on Cat stretch. Leave the others unanswered.
    - [ ] Cat stretch reads "Next time: 0:15".

## 4. By voice: the session note (2 minutes)

11. On the same screen find **How did it go?** and tap **Record**.
    - [ ] The first time, iOS asks for **Speech Recognition** and **Microphone**. Allow both.
    - [ ] The status reads "Listening. Tap Stop when you're done."
12. Say a sentence, pause for three seconds, then say another.
    - [ ] The words appear while you talk, and the words from before the pause are still there.
13. Tap **Stop** right after your last word.
    - [ ] It reads "Finishing…" for a moment, your last word is there, and then "Saved with this session."
14. Tap **Done**.

## 5. What was kept (1 minute)

15. Routines → **Phone test**.
    - [ ] Cat stretch now reads **1 × 15s**. World's Greatest Stretch is still 20s (you didn't answer).
    - [ ] A **Session notes · 1** section shows today's note.
16. Tap **Share** in that section.
    - [ ] The share sheet offers plain text: a heading, the date, minutes and sets, then your note. This is
          the text to paste into an AI chat.

That is the whole test.

## 6. Three fixes from the first phone test (3 minutes)

The 16 steps above were run on a phone on Dec 24–25 and all passed. Three things were asked for then
(prompts 347–349). These five steps check them.

17. Gear → under *Timers*, with **Speak when a timer ends** on:
    - [ ] **Voice**, **Speed** and **Play a sample** are there.
    - [ ] **Play a sample** says "Time's up. Next up, Cat stretch."
18. Tap **Voice**, pick another voice, go back, **Play a sample**. Set **Speed** to Faster, **Play a sample**.
    - [ ] The sample is in the voice you picked, and faster. Leave it on the voice and speed you like.
    - [ ] The list has "System default" on top, then the most natural voices first. (Enhanced and Premium
          voices appear only after you download them in the iPhone's Settings, under Accessibility.)
19. **Phone test** → **Start Workout**. Run Cat stretch to zero, then start World's Greatest Stretch and let
    set 1 finish.
    - [ ] The timer's line is in the voice you picked.
    - [ ] The rest ring is as large as the timer's ring: the ring does not shrink when the rest starts.
20. On set 2, tap **Start**, then tap **Record a set** under the timer.
    - [ ] It reads "The timer is running. Stop it first: a recording times the set by itself." and the camera
          does not open. Tap **Stop & log**.

## 7. Record while timing (4 minutes)

Asked for during step 20 (prompt 350): on a timed drill, Record a set runs the set's timer on the camera.

21. On **Hamstring stretch** (0:30) tap **Record a set**. Don't record yet.
    - [ ] The camera shows **0:30** with "Starts when you record".
22. Tap the red button and wait for zero without touching anything.
    - [ ] The time counts down on the camera, with "of 0:30".
    - [ ] At zero the recording stops and the camera closes by itself.
    - [ ] Then the voice says "Time's up. Next up, Goblet squat." and one set of 0:30 is logged.
23. Finish the workout (log or skip the squats), then open the session from **History** and play the clip on
    Hamstring stretch.
    - [ ] The clip is on that set, about 30 seconds long, with its sound, and the voice is **not** in it.
24. Start **Phone test** again. On Cat stretch tap **Record a set**, record, and at about 0:05 tap
    **Stop & log set**.
    - [ ] One set of about 5 seconds is logged, with the clip, and there is no voice.
25. On World's Greatest Stretch tap **Record a set**, open the camera's settings tray and turn
    **Stop recording when the timer ends** off. Record and wait past zero.
    - [ ] At zero a green frame flashes, the timer turns green and counts up ("Past 0:15. Stop to log the set"), and the camera
          keeps recording. There is no voice.
    - [ ] Tap the red button a few seconds later: the set logged is as long as the clip (about 0:20 if you
          stopped five seconds past zero), not 0:15. Turn the switch back on if you prefer it.
26. Gear → **Record a set times it** off. On a timed drill tap **Record a set**.
    - [ ] The camera has no timer on it, and Stop & log logs the clip's length, as before. Turn it back on.
27. A count-up: Quick Session → **Timed exercise** → **Free hold** → **Record a set**.
    - [ ] The camera shows **0:00** and "Counts up when you record"; recording counts up; **Stop & log set**
          logs the seconds on the clock. Discard the session.

## 8. The last fixes (2 minutes)

These came after the phone test, from two reviews on Dec 28. Start **Phone test** again.

28. On Cat stretch tap **Start** and let it finish, so its one set is done. Tap **‹** to go back to it, then tap
    **Record a set** and film about 20 seconds, then **Stop & log set**. While the button reads "Saving clip…"
    tap **Next: World's Greatest Stretch**.
    - [ ] The camera stays open until you stop it.
    - [ ] The screen moves on a moment after the tap, and the filmed set is on Cat stretch with its clip.
29. Check that the camera's **Stop recording when the timer ends** is on (step 25 turned it off). On World's
    Greatest Stretch let set 1 finish. During the 10-second rest tap **Record a set** and record until
    the camera closes by itself.
    - [ ] Play the clip afterwards: no "Rest over" in it, and its sound is intact.
30. On Hamstring stretch tap **Record a set**, record, and tap **Stop & log set** after about 20 seconds. While
    the button reads "Saving clip…" tap **Finish**. (If it was too quick to see, that is fine: skip this one.)
    - [ ] The finish screen opens a moment later, and the filmed set is in the session with its clip.

## Afterwards

- The test session is in your History like any workout, and its goblet squat sets count as lifts. Delete the
  session there if you don't want it in your numbers.
- Delete **Phone test** from Routines when you're done. It does not come back, in this build or a later one.

## If you have two more minutes

No simulator test drives these four; their rules are unit-tested, the screens are not.

- Gear → **Speak when a timer ends** off → start Phone test and run Cat stretch to zero: no voice, and the
  set is still logged. Discard the workout.
- Gear → **Open routines in focus mode** off → start Phone test: it opens on the normal session screen, and
  the focus button (the scope icon) switches to focus mode. Discard.
- In a running session, tap **Order & sets** at the bottom, change a set count with **Also update "Phone
  test"** off, and **Save**: the count changes for that session only.
- Lock the phone while a count-down runs: nothing is said at zero, and the set is logged in full when you
  come back. That is how it works for now (see "Left out on purpose").

## Covered automatically (you don't need to do these)

On GitHub's Mac build machines, in the iOS simulator.

UI tests tap through these on a simulator, so they are off your list:

- The full-screen timer: Start, Pause (the time stops), Resume, **Stop & log**, and the logged set.
- A routine opening in focus mode, **Normal view** and back, and moving between drills.
- Leaving a drill while its timer runs: it asks "The timer is still running" and logs the run.
- **Order & sets** on a routine's page: moving a block, and the order still there on reopening.
- A note typed on the finish screen showing on the session's page.
- A timed exercise in a Quick Session, logged with the live timer.

Unit tests check the rules behind what you look at on the phone:

- The spoken line's wording for every case (next drill, next set, last one, rest over) and when a late line
  is dropped.
- The ramp's numbers for holds and weights, the Next time verdicts and steps, and that a routine changes
  only on a tap.
- Order & sets applied to a routine and to a running session; a session note's clean-up, export text, and
  backup and restore; how a dictated take is pieced together across a pause.
- The **Phone test** routine itself: its four drills, that it is added once, that a deleted copy stays
  deleted, that no other routine is changed, and that test launches never get it.

Results, Dec 24, on commit `ea4143e` (the features with the review fixes): 4,220 unit tests pass, 12 skipped
by design; 52 UI tests on these screens pass. Across the whole UI suite 311 tests pass and none fail; seven
of its eight groups ran on Dec 23, on the commit before the review fixes.

The three fixes in section 6 and record while timing in section 7 (prompts 347–350) came after all of these
runs. A simulator UI test drives section 7 with a stand-in camera that records nothing (the count-up logging one
set, and the count-down closing the camera at zero); a real recording, its sound and the voice are yours.
On a Mac simulator, Dec 26: the whole unit suite passed (4,266 tests, 12 skipped by design) and the two
record-while-timing UI tests passed. Two small changes came after that run, from the phone check on Dec 28 (the
green cue at zero in place of a vibration, and a recording past zero logging its whole length): for those only
the 46 timer and camera-settings unit tests were re-run, and they pass. The other six focus-mode UI tests last
ran before the two new UI tests were corrected. No test listens to the voice or films a clip.

Sections 6 and 7 were run on a phone on Dec 25–28 and passed, with those two changes made along the way.

The commit that adds Phone test came after those runs. Its build and tests were started on GitHub on Dec 24
and had not finished when this was written.

An independent code review on Dec 24 found 9 issues and no blocker; eight are fixed. Open: nothing is said at
zero while the phone is locked (that needs a notification).

A second independent review on Dec 28 read prompts 346–350 (the Phone test routine, the three fixes and record
while timing). It found no blocker, two issues worth fixing and four minor ones; all six are fixed. The two that
mattered: "Rest over" could be spoken into a recording when a rest ran out under the camera, and a recording
that failed to save could leave the camera unable to stop. Neither fix has been tried on a phone (section 8).

On a Mac simulator, Dec 28, with the review fixes: the whole unit suite passed (4,271 tests, 12 skipped by
design), and so did all 16 UI tests of the four classes on these screens (focus mode and record while timing,
the session note, the camera, timed sets). The same tests also passed on the commit before the fixes.

A third review on Dec 28 read those six fixes. Five hold. One had a gap: tapping Next, Finish, Normal view or ‹ ›
in focus mode while a clip was still being saved could lose the filmed set. It is fixed, and the fix had its own
review. No simulator test can cover it, because the stand-in camera saves no clip: section 8 is its check.

## What no test can do

- Nothing was run on a phone before you.
- No test listens to the speaker or talks into the microphone: the voice line and dictation need your ears
  and your voice.
- A count-down reaching zero by itself, the ramp's numbers on the timer and the Next time card are checked
  by logic tests only, which is why they are on this list.
- The Live Activity and the lock screen were not changed and not rechecked.

## Left out on purpose

- The next set does not start by itself; you tap Start each time.
- The voice speaks while Snappet is on screen (the screen is kept awake while a timer runs). With the phone
  locked or another app in front nothing is said; the set is logged, in full, when you come back.
- A ramp is not carried in a routine's QR code.
- The note is written on the finish screen only; the session's page shows it read-only.
- Before a public release: the privacy policy does not mention the microphone or speech recognition.
