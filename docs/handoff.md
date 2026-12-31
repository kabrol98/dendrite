# Handoff, 2026-12-30

For the agent continuing Dendrite on another Mac. This file is public: keep personal details, dates of travel, account details and signing IDs out of it. The owner will supply those in chat.

`main` holds all work to date. Do not reuse worktrees or branches from the first Mac; the leftover `t3/*` branches on GitHub are merged.

## Where things stand

| Area | State | Read |
|---|---|---|
| ChatGPT sign-in | Works live on the owner's iPad, including streaming, images, relaunch and disconnect. The student's iPad and plan are untested. | [Results](tasks/000-results.md), [contract](tasks/000-contract.md) |
| Student app, version 0.1 | Today, Tutor, Recall and Progress work. Runs on the owner's iPad with live ChatGPT and Apple Pencil. | [App](../ios/README.md), [design notes](design/README.md) |
| Core logic and storage | Used by the app; tested on macOS and in the simulator | [Package](../Packages/DendriteCore) |
| Amino acid deck | 20 structures and 40 code cards. Fact-checked, but stays "pending human review" until the student has used it. | [Deck](../curriculum/amino_acids.json), [drawings](../curriculum/amino_acid_structures.json), [review sheet](../curriculum/amino_acids_review.md) |
| Backup export and import | Works in the simulator through the system file dialogs, including after a reinstall. Not yet tried on an iPad. | [Stored data](../ios/README.md#stored-data) |
| TestFlight rehearsal | Not started; waiting on Apple Developer enrollment | [Task](tasks/001-release.md) |
| CI | None | |

`ios/` is the student app. It grew out of the sign-in test app and keeps that code in `SignIn/`. `spikes/loopback/` is the earlier callback test, kept only for repeating it on another iPad.

## Finish the sign-in checks

The owner's iPad passed every check in version 0.1. What remains is to repeat the sign-in on the student's iPad and plan. Get the student's agreement first, because it registers an app on their account.

Record it in [the results](tasks/000-results.md). The owner's approval covered one live test on their own account. Ask before any other live sign-in or registration.

## Next work

1. **TestFlight rehearsal** as soon as enrollment is done. Choose the permanent bundle ID and try a backup and restore on an iPad first. It needs the student's iPad, which is available only for a short time, so it comes before more features.
2. **Test version 0.1** with VoiceOver, a hardware keyboard and iPadOS 17.
3. **Minimal CI**, running the commands below.

## Decisions already made

- **Merging:** pull requests, merged by the agent that leads the work. See [AGENTS.md](../AGENTS.md).
- **Way of working:** one lead thread plans, briefs, reviews and merges. Larger work goes to sub-agents, each in its own worktree. Small review fixes are made directly.
- **Policy:** sign-in works technically, so treat it as permitted. Do not contact OpenAI or reopen this without new evidence.
- **Accepted sign-in limits:** no paid fallback, shared plan usage limits, regional refusals, history resent with each request, no output-length parameter, and signing in again after 30 idle days.
- **Recall:** crossing midnight counts as delayed. Correct cards return after 1, 3, 7 and 14 days, then every 30. There is no daily limit; add one if the load is too much.
- **Tutor context:** incoming topic links stay off. Suggest turning on `followsIncomingEdges` after some real sessions.
- **Recall answers:** Structure and Code are typed and scored. Drawings are self-rated, kept apart and never scheduled.
- **Deletion:** "delete all" also erases edited topics.
- **Backups:** include tutor conversations, never the ChatGPT sign-in. A restore replaces everything and never merges.
- **Target:** iPadOS 17 or later until the student's device details arrive.

## Traps when building the app

- A free Personal Team build stops opening after 7 days. Give it a temporary bundle ID, so the permanent one stays free for the paid team.
- Name nothing `Observation` in the package: it clashes with Swift's `@Observable`. The core type is `StudyObservation`.
- `PKCanvasView`'s `.default` drawing policy ignores fingers unless a tool picker is showing. `InkPad` reads the iPad's Pencil setting instead.
- The app allows one window. Two would each hold their own lesson and ink and overwrite each other.
- Work that can finish after "Erase all study data" or a restore must check `StudyModel.generation` before saving.
- Recall asks for the full amino acid name. A small spelling mistake counts as right and shows the spelling. Text that is not a name, such as "Asp", or that could mean two, such as "lycine", asks for another try and records nothing.
- Use a font that distinguishes capital I from lowercase l.
- "Name the aromatic amino acids" expects Phe, Tyr and Trp. The deck's aromatic flag also includes His, so do not generate the answer from it.
- The deck's SMILES are uncharged. Show the drawings in `amino_acid_structures.json`, which are at pH 7.4.
- Use `isReady` to decide whether a card is due. After travel, `dueDay` can show a different day.
- Share one `SQLiteStudyStore` per file. In review, two instances writing at once lost writes to "database is locked" errors.
- Close the sign-in sheet with `cancel()` when the callback arrives; its completion handler does not run.
- Give `beginBackgroundTask` an expiration handler, or iPadOS can end the app during sign-in.

## Set up the new Mac

1. Install Xcode 26.6 or later from the App Store, then run:

   ```sh
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -license
   sudo xcodebuild -runFirstLaunch
   xcodebuild -downloadPlatform iOS
   ```

2. Clone the repo, and set the git name and email to use for its public commits.
3. In Xcode → Settings → Accounts, add the Apple account. Create `ios/Signing.local.xcconfig` as described in [ios/README.md](../ios/README.md). Git ignores it, so it does not come with the clone.
4. Connect the iPad and trust the new Mac. Keep the same signing team and bundle ID, so the app updates in place and keeps its history and sign-in.
5. Boot an iPad simulator once from Xcode. T3 Code's device tools hide simulators that have never been started.

Then check that everything runs, from the repo root:

```sh
python3 fixtures/check.py
python3 fixtures/check_amino_acids.py
cd ios && ./test.sh
```

Expect both checks to pass, 83 package tests and 94 app tests. No test contacts OpenAI.

## Suggested skills

If they are installed on the new Mac:

- `run`: launch an app in the simulator
- `tdd`: feature work on the package
- `code-review`: before merging larger changes
- `diagnose`: sign-in or TestFlight failures
- `handoff`: when the lead thread is replaced
