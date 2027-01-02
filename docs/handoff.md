# Handoff, 2027-01-02

For the agent continuing Dendrite on another Mac. This file is public: keep personal details, dates of travel, account details and signing IDs out of it. The owner will supply those in chat.

`main` holds all work to date. Do not reuse worktrees or branches from the first Mac; the leftover `t3/*` branches on GitHub are merged.

## Where things stand

| Area | State | Read |
|---|---|---|
| ChatGPT sign-in | Works live on the owner's iPad (Pro) and the student's iPad (Plus). | [Results](tasks/000-results.md), [contract](tasks/000-contract.md) |
| Student app, version 0.6.3 | Today, Tutor, Recall and Progress work. The student's iPad has 0.6.1 (18). 0.6.3 (20) is built and not uploaded. | [App](../ios/README.md), [design notes](design/README.md) |
| Core logic and storage | Used by the app; tested on macOS and in the simulator | [Package](../Packages/DendriteCore) |
| Amino acid deck | 20 structures and 40 code cards. Fact-checked, but stays "pending human review" until the student has used it. | [Deck](../curriculum/amino_acids.json), [drawings](../curriculum/amino_acid_structures.json), [review sheet](../curriculum/amino_acids_review.md) |
| Functional group deck | 35 groups, 27 of them core, and 15 molecules, with drawings. Two models agreed with every key without seeing it, but it stays "pending human review". In Recall: name, draw, and find the groups in a molecule. Tried in the simulator only. | [Review sheet and answer rule](../curriculum/functional_groups_review.md), [deck](../curriculum/functional_groups.json) |
| Equations and pathways | 79 equations with problems the app makes, and 15 pathways to put in order, name enzymes and recall controls. Two models checked each without seeing the other's work, but they stay "pending human review". Tried in the simulator only. | [Drills](tasks/008-equations-pathways.md) |
| Operon exercise | Six offline questions in Today and Tutor. Fact-checked, but stays "pending human review" until a person has reviewed it. | [Review sheet](operons-review.md) |
| Practice exam calendar | The student adds exams, and gets up to three goals before the next one: missed questions, a weak topic, due cards, lessons and amino acids. Opens from Today. Tried in the simulator only. | [Goal rules](learning.md#goals-before-a-practice-exam) |
| Exam mistake log | From an exam’s own day, the student logs each missed question: section, topic, reason and an optional note. Tried in the simulator only. | [Rules](learning.md#mistakes-on-a-practice-exam) |
| Practice exam scores | The student enters her section scores by hand, with results by subject if she has them. Progress shows each exam and how each section moved. Recorded and shown only. Tried in the simulator only. | [Rules](learning.md#practice-exam-scores) |
| Importing a score report | The student picks her course’s PDF, checks what was read and saves it. Progress shows each report by foundational concept, and from the next day Your week and the check-up look at the weakest ones first among topics without a label. The reader was compared with one real report, and the tests draw made-up ones. Tried in the simulator only. | [Rules](learning.md#importing-a-score-report) |
| Stronger and weaker topics | Progress labels each broad topic from answers without help, lists what to work on, and suggests rewatching a video after misses on two days. Tried in the simulator only. | [Rules](learning.md#stronger-and-weaker-topics) |
| Topic connections and review reasons | The student can rename and connect topics, and sees why each recall card is showing and what is coming up. Tried in the simulator only. | [App](../ios/README.md#code-map) |
| Topic map and fact cards | 452 topics and 1,245 cards across all 31 categories, pending human review. Each card is tied to an OpenStax passage, and 786 are marked core. Every set had a blind check and a second model's review, and [the fixes are in](../curriculum/cards/review.md). Recall schedules the core cards and lets the student browse the rest. Tried in the simulator only. | [Cards](../curriculum/cards/README.md), [app](tasks/004-fact-cards.md) |
| Question bank | 2,076 questions, about 15 for each of 140 broad topics, pending human review. Two models answered each one without the key, and all were compared with published textbook exercises. | [Review sheet](../curriculum/questions_review.md), [sessions](tasks/003-question-bank.md) |
| Science passages | 159 passages with 728 questions, with charts and tables: 39 in biology, 60 in chemistry and physics, and 60 in psychology. Opens from Study session. Tried in the simulator only. | [Rules](tasks/009-passages.md), [format](../curriculum/passages.md) |
| Your week | Suggests what to do each day from weak topics, logged mistakes and exam dates, with a 10-question check-up. She can swap or skip its suggestions. Tried in the simulator only. | [Rules](learning.md#your-week) |
| Timed sections | One science section against the clock, full or half length, with results by passage and topic and no score. Opens from Study session. Tried in the simulator only. | [Rules](tasks/010-timed-sections.md) |
| Recall and Tutor by topic | One daily review joins facts, amino acids and functional groups. Any topic can be practiced on its own, and has its own saved tutor chat. Tried in the simulator, with the fake tutor only. | [Rules](learning.md#one-daily-review) |
| Guided lessons | 139 lessons of 5 to 10 minutes, one for every broad topic but Functional groups, with 40 pictures. Source-checked by two models, not by a person. Tried in the simulator only. | [Rules](learning.md#guided-lessons), [format](../curriculum/lessons_guide.md) |
| Working on a gap | Finds a weak topic, helps fix the mix-up with the tutor, a lesson or alone, then asks new questions. Tried with real ChatGPT in 160 made-up conversations, with no serious problem found, and in the simulator with the fake tutor. | [Rules](learning.md#working-on-a-gap), [tutor](tutor.md#working-on-a-gap) |
| What the tutor remembers | A notebook, the first card in Progress since 0.6.3. It holds mix-ups she confirmed or wrote, and what the app notices: likely mix-ups, cards she keeps forgetting, weak topics, low areas of a score report and how she takes exams. Her mix-ups come back as one new question after 3 days or more. Once she agrees, the tutor gets a short summary of it with every chat and gap session. Tried in the simulator with the fake tutor only, so how real ChatGPT uses it isn’t known. | [Rules](learning.md#what-the-tutor-remembers), [what is sent](tutor.md#what-the-tutor-is-told-about-her) |
| Fix Pip's mistake | New in 0.6.3. Ten worked problems, each on its own topic, where a made-up student goes wrong at one step. She finds it, then answers a new question alone. On a topic's page in Tutor and on notebook notes. Offline. Tried in the simulator only. | [Rules](learning.md#fix-pips-mistake), [format](../curriculum/worked-mistakes/README.md) |
| Teach Pip | She explains one of three topics to a made-up student, and sees which points she covered. ChatGPT only judges, in a fixed form. Tried in the simulator with the fake tutor only, so how well real ChatGPT judges isn’t known. | [Rules](learning.md#teach-pip), [tutor](tutor.md#teach-pip) |
| Question top-ups | Off until the student turns them on. Adds source-checked questions made in three ChatGPT requests. One live run made 50 questions: every key was right, but 18 needed edits, so a person should review them first. | [Top-ups](tasks/007-question-top-ups.md), [generator](tasks/002-study-sessions.md) |
| Feature tour | Six short steps on a new install and after a restore: settings, then what the app can do. Someone who updates from before the notebook gets four steps on what is new, once, and not right after the six. Tried in the simulator only. | [Rules](../ios/README.md#feature-tour) |
| Hardware keyboard | Every main flow works with keys. Tried in the simulator only, on iPadOS 27. | [Shortcuts](../ios/README.md#hardware-keyboard) |
| What’s new | One line on Today after an update, leading to what was added. Also in Profile. Tried in the simulator only. | [Rules](../ios/README.md#whats-new) |
| Sharing progress | The student can share a summary and a data file by hand. Nothing is sent without her tap. Tried in the simulator only. | [What’s in them](../ios/README.md#sharing-progress) |
| Backup export and import | Saving and restoring work on an iPad. Restoring after a reinstall has only been tried in the simulator, and restoring under another bundle ID is untested. | [Stored data](../ios/README.md#stored-data) |
| TestFlight | Uploads work; the newest there is 0.6.1 (18), which the student uses. 0.6.3 (20) is built from `35f548c`, the same code as `main` at #60, and **not uploaded**. Updating to it from 0.6.1 was rehearsed on a simulator with made-up data, and no loss was found. [Version numbers](tasks/001-release.md#version-numbers) go up only for what reaches her. | [Task](tasks/001-release.md) |
| CI | Runs the tests and an unsigned Release build on every pull request | [Workflow](../.github/workflows/tests.yml) |

`ios/` is the student app. It grew out of the sign-in test app and keeps that code in `SignIn/`. `spikes/loopback/` is the earlier callback test, kept only for repeating it on another iPad.

## Sign-in checks

Done on both iPads. [The results](tasks/000-results.md) list what is still unknown. Ask before any other live sign-in or registration.

## Next work

1. **Decide on the next upload.** 0.6.3 (20) is ready, but it was built before the fixes to what its rehearsal found: Undo in the notebook, a second tour after a restore, where What's new leads for Fix Pip's mistake, and the teaching style at a new text size. Uploading needs the owner's approval.
2. **Test** with VoiceOver, a keyboard case and iPadOS 17.

## Decisions already made

- **Merging:** pull requests, merged by the agent that leads the work. See [AGENTS.md](../AGENTS.md).
- **Way of working:** one lead thread plans, briefs, reviews and merges. Larger work goes to sub-agents, each in its own worktree. Small review fixes are made directly.
- **Policy:** sign-in works technically, so treat it as permitted. Do not contact OpenAI or reopen this without new evidence.
- **Accepted sign-in limits:** no paid fallback, shared plan usage limits, regional refusals, history resent with each request, no output-length parameter, and signing in again after 30 idle days.
- **Recall:** crossing midnight counts as delayed. Correct cards return after 1, 3, 7 and 14 days, then every 30. All cards share [one daily review](learning.md#one-daily-review) of about 30 minutes. In a topic session, a right answer moves a review only if the card is due, and a miss always brings the card back.
- **Tutor context:** incoming topic links stay off. Suggest turning on `followsIncomingEdges` after some real sessions.
- **Topic names:** renaming keeps the old name as an alias, so logging it still finds the topic. The tutor is not told how a connection is worded.
- **Recall answers:** Names, codes and the groups in a molecule are typed and scored. Drawings are self-rated and kept apart from scores. Since 2026-12-30 the ratings bring drawings back [on the typed cards' intervals](learning.md#self-rated-drawings). ChatGPT can [check a drawing](learning.md#checking-a-drawing-with-chatgpt), but only suggests the rating.
- **Practice exams:** kept in the app only, with no calendar access or notifications. Since 2027-01-01 she can [enter her scores](learning.md#practice-exam-scores), which are recorded and shown and change nothing else. An [imported report](learning.md#what-a-report-changes) also adds suggestions to Your week, for at most half of it. No predictions, targets, percentiles or readiness claims. Scores go with their exam, and deleting an exam that has them asks first. Logged mistakes are kept when their exam is deleted, moved or cannot be read. Never store an exam question’s text.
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
python3 fixtures/check_functional_groups.py
python3 fixtures/check_cards.py
cd ios && ./test.sh
```

Expect all four checks and every package and app test to pass. No test contacts OpenAI.

## Suggested skills

Project skills in `.agents/skills/` (symlinked under `.claude/skills/`):

- `overnight-commander`: unattended multi-hour / overnight commander runs
- `content-verify-pipeline`: source-grounded MCAT content authoring, blind checks, and proofreading
- `ios-playtest-and-rehearsal`: isolated iPad Simulator playtests and TestFlight migration rehearsals
- `release-train`: archiving, binary sanity checks, and headless TestFlight uploads
- `planning-offload`: non-blocking roadmap realignment and feature scoping threads
- `live-llm-eval`: synthetic live-ChatGPT evals and blind transcript grading

Global skills (if installed on the Mac):

- `design-options`: 2–3 distinct clickable HTML mockups before writing UI code
- `tdd`: feature work on the package
- `code-review`: before merging larger changes
- `diagnosing-bugs`: sign-in or TestFlight failures
- `handoff`: when the lead thread is replaced
