---
name: ios-playtest-and-rehearsal
description: Playtest Dendrite end-to-end in an iPad Simulator or rehearse a student update and backup/restore migration. Use whenever verifying UI flows, Dynamic Type, landscape/keyboard layouts, upgrade safety from an older release tag, or TestFlight migration on iPad Simulator.
---

Run fast, isolated, high-signal iPad Simulator playtests and upgrade rehearsals without colliding with parallel agents or touching physical iPads.

## Isolation & Safety Setup (mandatory before any simulator action)

1. **Assign one simulator UDID** (match the target device, e.g., iPad Air 11-inch (M4) for the student's model) and confirm no other agent is using it. Never touch a physical iPad unless explicitly assigned.
2. **Use a private temp directory:** Create `WORK=$(mktemp -d "${TMPDIR:-/tmp}/dendrite-playtest.XXXXXX")` for all helper scripts and screenshots. Never write to shared `/tmp/ad.sh` or other fixed `/tmp` filenames.
3. **Launch with `-demo`:** Always launch the app with `-demo` (and `-seed <scenario>` when jumping directly to a test state) so no real ChatGPT sign-in or network request can ever fire.
4. **Drive via T3 device tools:** Call `device_open` and use its bound `agent-device` command for launches, taps, text entry, rotation, and screenshots. Note known quirks: after rotation, prefer element coordinates if label taps fail; in "Find the groups", verify text entry landed completely.

## Fast State Setup (`-seed`)

Use `-demo -seed <scenario>` (Debug builds) instead of spending 30+ turns clicking through setup by hand:
- `empty` — clean install, onboarding tour active
- `v013-history` — migrated student history (answers, drawings, chats, exams, sessions)
- `weak-topic` — "Needs work" topic with missed questions and due recall cards
- `exam-tomorrow` — practice exam tomorrow with prep goals and logged mistakes
- `open-work` — unfinished lesson, passage, and study session ("Jump back in")
- `long-history` — large synthetic history for responsiveness checks

## Playtest Matrix

Verify each applicable dimension and record exact screenshots/evidence:

1. **Core user journeys:** Today → daily review (including typos, misses, "I was right"), topic recall (amino acids, functional groups, equations, pathways), guided lesson (resume mid-lesson), study session, science passage, timed section, Your week, and Tutor chat (fake provider).
2. **Hardest iPad layouts:** Portrait, Landscape, **Landscape + software keyboard open + Accessibility XXL** (verify molecule drawings stay uncropped, feedback stays visible above keyboard, Save/Done stays reachable under search bars).
3. **Interaction & battery invariants:** Rapid double-tap on grading, navigation, and destructive buttons (must never submit the next question or trigger duplicate deletes); verify idle CPU stays `<1%` on split/chart screens (`ps -o %cpu= -p $(pgrep -x Dendrite)`).
4. **Upgrade & backup/restore rehearsal (when shipping to the student):**
   - Build the student's live release tag (e.g. `v0.1.3`) under the old bundle ID and the candidate under the TestFlight bundle ID, both installed simultaneously.
   - Export a `.dendritebackup` through the real UI in the old app, restore in the new app, relaunch, and diff SQLite row counts (attempts, review due dates, drawings, messages, exams, mistakes, settings).
   - Test interrupted mid-restore kill, damaged backup refusal, and erase-all recovery.

## Completion Criterion

Return:
- Clear **Ship / Block** verdict (separating release blockers/bugs from minor polish).
- Exact simulator model, commit SHA, scenarios verified, and what remains untested on physical hardware (Apple Pencil, real ChatGPT, iCloud Drive, VoiceOver).
- Cleanup confirmation: temporary test apps/files removed and temp directory deleted.
