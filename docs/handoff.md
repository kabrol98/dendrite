# Handoff, 2026-12-30

For the agent continuing Dendrite on another Mac. This file is public: keep personal details, dates of travel, account details and signing IDs out of it. The owner will supply those in chat.

`main` holds all work to date. Do not reuse worktrees or branches from the first Mac; the leftover `t3/*` branches on GitHub are merged.

## Where things stand

| Area | State | Read |
|---|---|---|
| ChatGPT sign-in | Works live on the owner's iPad, including streaming and structured output. A few checks remain, listed below. | [Results](tasks/000-results.md), [contract](tasks/000-contract.md), [app](../ios/README.md) |
| Core logic and storage | 61 tests pass on macOS. Compiles for iOS; never run on an iPad. Independently reviewed and fixed. | [Package](../Packages/DendriteCore), PRs #3 and #4 |
| Amino acid deck | Fact-checked, but stays "pending human review" until the student has used it. No reference drawings yet. | [Deck](../curriculum/amino_acids.json), [review sheet](../curriculum/amino_acids_review.md) |
| Student app | Not started | [Scope](product.md) |
| TestFlight rehearsal | Not started; waiting on Apple Developer enrollment | [Task](tasks/001-release.md) |
| CI | None | |

`ios/` is the disposable sign-in app, not the student app. `spikes/loopback/` is the earlier callback test, kept only for repeating it on another iPad.

## Finish the sign-in spike

These need the owner and an iPad, not new code:

1. Relaunch the test app, switch to Live, and confirm it is still signed in.
2. Tap Disconnect and confirm that access was revoked.
3. Confirm whether the second live request was the image test, and whether its answer was right.
4. Repeat the sign-in on the student's iPad and plan. Get the student's agreement first, because it registers an app on their account.

Record each in [the results](tasks/000-results.md). The owner's approval covered one live test on their own account. Ask before any other live sign-in or registration.

## Next work

1. **TestFlight rehearsal** as soon as enrollment is done. It needs the student's iPad, which is available only for a short time, so it comes before features.
2. **Version 0.1.** The owner has been asked whether to start with plain screens before the mockups arrive, and has not answered. The recommendation was yes: amino acid trainer, lesson log and tutor chat. Do not create the mockups; the owner is making them.
3. **Minimal CI**, running the commands below.

## Decisions already made

- **Merging:** pull requests, merged by the agent that leads the work. See [AGENTS.md](../AGENTS.md).
- **Way of working:** one lead thread plans, briefs, reviews and merges. Larger work goes to sub-agents, each in its own worktree. Small review fixes are made directly.
- **Policy:** sign-in works technically, so treat it as permitted. Do not contact OpenAI or reopen this without new evidence.
- **Accepted sign-in limits:** no paid fallback, shared plan usage limits, regional refusals, history resent with each request, no output-length parameter, and signing in again after 30 idle days.
- **Recall:** crossing midnight counts as delayed. Correct cards return after 1, 3, 7 and 14 days, then every 30. There is no daily limit; add one if the load is too much.
- **Tutor context:** incoming topic links stay off. Suggest turning on `followsIncomingEdges` after some real sessions.
- **Deletion:** "delete all" also erases edited topics.
- **Target:** iPadOS 17 or later until the student's device details arrive.

## Traps when building the app

- Recall asks for the full amino acid name, so "Asp" for D is marked wrong. Build typed answers with `TypedItem` and the deck's `accepted_answers`. There is no deck loader yet.
- Use a font that distinguishes capital I from lowercase l.
- "Name the aromatic amino acids" expects Phe, Tyr and Trp. The deck's aromatic flag also includes His, so do not generate the answer from it.
- The deck's SMILES are uncharged. Do not show them as the form at pH 7.4.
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
4. Connect the iPad and trust the new Mac. Use the same signing team, so the test app updates in place. A different team cannot read the sign-in it saved.
5. Boot an iPad simulator once from Xcode. T3 Code's device tools hide simulators that have never been started.

Then check that everything runs, from the repo root:

```sh
python3 fixtures/check.py
python3 fixtures/check_amino_acids.py
Packages/DendriteCore/test.sh
cd ios && xcodebuild test -project DendriteAuthSpike.xcodeproj -scheme DendriteAuthSpike \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' -derivedDataPath DerivedData
```

Expect both checks to pass, 61 package tests and 60 app tests. No test contacts OpenAI.

## Suggested skills

If they are installed on the new Mac:

- `run`: launch an app in the simulator
- `tdd`: feature work on the package
- `code-review`: before merging larger changes
- `diagnose`: sign-in or TestFlight failures
- `handoff`: when the lead thread is replaced
