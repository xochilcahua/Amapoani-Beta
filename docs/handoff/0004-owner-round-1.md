# The owner's first test, 23 December 2026

Build tested: `992c5d2`. What the owner reported, and what was decided.

| # | Report | Wanted |
|---|---|---|
| 1 | Pressing the microphone closes the app | Fix. Two crash reports: the tap closure in `AVAudioInputDevice.start` inherits main-actor isolation and is called on an audio thread |
| 2 | Shortcuts work only sometimes: summon, read aloud, dictate, edit draft | Work every time, as in the old app (`app/`) |
| 3 | Command-Control-A does not hide the Capsule | One press shows, the next hides |
| 4 | Models went into their own folder | The one shared folder, `~/Library/Application Support/Local Speech Models`, for the test build too |
| 5 | Dark look too dark and too blue; light look too white | Dark: a little lighter and greyer. Light: a little softer. Small steps |
| 6 | Capsule too small to see and grab | A little bigger by default, and a size slider with a lower and an upper limit |
| 7 | App icon choices do nothing | Rosa and Azul must visibly change the icon |
| 8 | Preferred expansion | Automatic, Upward, Downward. Automatic chooses by room; the other two always go that way |
| 9 | Replacing one word with another in Dictation is missing | Offer it. It is in neither the baseline source nor its history |
| 10 | Muting symbols and words when reading cannot be found | It exists as "Edit Skip List"; make it easy to find |
| 11 | Preparing models takes long | Accepted; must not repeat without need |

CUE runs `Contents/MacOS/ahampo-speech` from `/Applications/Amapoani.app` and reads the preferences of `local.ahampo.capsule`. Removing the installed app stops speech in CUE until CUE is changed.

## Outcome, 23 December 2026

All eleven points are done and merged at `889aeda`. 972 tests pass; about 30 of them skip without real models or recordings.

Causes found in the live app, which no test had caught:

- The microphone tap block was bound to the main thread and crashed the app.
- The microphone key was remapped on a virtual device (VendorID 1452) instead of the built-in keyboard, which reports VendorID 0 and is matched by Product.
- The test build registered no shortcuts while the installed app was running.
- The Capsule did not take the keyboard at launch, from the menu or on reopen.
- Every ad hoc build lost its Accessibility permission. Builds for the owner are now signed: `AMAPOANI_SIGN_IDENTITY="AHAMPO Local Development" scripts/bundle-app.sh`.

Decided by the owner:

- Read aloud and Start Dictation work from any app while the Capsule is visible.
- The Capsule takes the keyboard whenever a Dictation starts, and never takes it back after the user clicks elsewhere.

Open:

- After Escape, or a Dictation without speech, the Capsule keeps the keyboard. Ask the owner.
- Once, right after launch, the Capsule hid itself within 0.3 s. Not reproduced in three launches.
- `ReviewRegressionTests.loadingWorkerExitsWhenParentKilled` hung once; its wait needs a time limit.
- CUE needs the new speech program; its speech does not work until then. The old app is in the Trash.

**Lesson:** before the owner tests, start the real app and compare every system-facing value with the old app.
