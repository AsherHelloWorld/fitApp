# FitApp (iPhone)

SwiftUI logger that works fully offline. Data lives in a local SQLite database (GRDB) using the shared schema in `../schema/`.

Version 0.1 logs:
- **Lifting, live:** choose a routine (or an empty workout), adjust it for today (skip exercises, set counts, target reps), then log each exercise as a card of set rows: Set · Previous · Target · weight · reps · ✓. Checking a row saves that set immediately, so closing the app mid-workout loses nothing ("Resume lift"). Empty fields use last time's weight and the target reps. Add/remove sets and exercises on the fly. Finish with a knee rating and notes. kg or lb.

## Routines

Routines are loaded from `FitApp/Resources/routines.json` on launch. To change them, edit the file and **increase `version`**; the next launch replaces those routines' exercise lists (matched by routine id). Exercises are matched by name, case-insensitive, and created if missing. An in-app routine builder comes later.
- **Climbing sessions:** start/end, 1–10 "how strong did you feel" rating, knee rating, comments
- **Treadmill runs:** walk minutes + speed, run minutes + speed, number of loops, knee rating, notes. Shows total time, % running, distance and paces. Pre-filled from your last run.
- **Daily logs** (second row of buttons), each stored with its UTC time and time zone so it lines up with Whoop data later:
  - **Sleep:** bed and wake time (pre-filled from your usual times), 1–10 quality, notes. Manual until Whoop sleep is pulled in.
  - **Mind:** anytime check-in with optional 1–10 mood, focus (1 = brain fog), energy and stress (10 = very stressed), quick tags (weed/alcohol last night, caffeine, nicotine, social, sick) and free-text notes.
  - **Food:** free-text "what you ate", meal and optional calories.
  - **Study:** start/end, subject, 1–10 productivity, notes.
- Swipe to delete (soft delete), and **Export** (top right) writes every table to a JSON file you can save to Files / iCloud Drive.

## Build and install (free Apple ID, no paid account)

Needs a Mac with Xcode 16 or newer.

```sh
brew install xcodegen      # once
cd ios
xcodegen                   # generates FitApp.xcodeproj from project.yml
open FitApp.xcodeproj
```

In Xcode:
1. Xcode › Settings › Accounts: add your Apple ID.
2. Select the **FitApp** target › Signing & Capabilities › Team: pick your Personal Team. To stop re-picking it after every `xcodegen`, save your team id once. After picking the team in Xcode, run this from `ios/`; it copies the id into `~/.zshrc` for you:
   ```sh
   echo "export FITAPP_TEAM_ID=$(grep -m1 -o 'DEVELOPMENT_TEAM = [A-Z0-9]*' FitApp.xcodeproj/project.pbxproj | awk '{print $3}')" >> ~/.zshrc
   source ~/.zshrc
   echo $FITAPP_TEAM_ID
   xcodegen
   ```
   The `echo` should print a 10-character id. If the bundle id is taken, change `com.asherhelloworld.fitapp` to something unique.
3. Plug in your iPhone, pick it as the run destination, press **Run** (⌘R).
4. First time only, on the iPhone: Settings › General › VPN & Device Management › trust your developer certificate. Developer Mode may also need enabling (Settings › Privacy & Security › Developer Mode).

Free builds expire after 7 days. Connect the phone and press Run again to renew; the app's data is kept. Deleting the app deletes its data, so export first.

Re-run `xcodegen` after pulling changes that add or remove files.
