# Dendrite for iPad

The native SwiftUI app. iPadOS 17 or later, iPad only, Swift 6. Built with Xcode 27.3. Its only third-party package is GRDB, through [DendriteCore](../Packages/DendriteCore). It works offline except for questions to the tutor and checks of a drawing, which use the student's ChatGPT plan.

Every build connects to the student's real ChatGPT account. Each request follows a button tap, except [question top-ups](../docs/tasks/007-question-top-ups.md), which run by themselves once the student turns them on. A request is never repeated by itself, with one exception: while [working on a gap](../docs/tutor.md#working-on-a-gap), a reply the app can't use is asked for once more.

To work on the app without an account, launch a Debug build with the argument `-demo` (Xcode: Product → Scheme → Edit Scheme → Arguments). It uses a fake provider inside the app, labeled "demo", and made-up questions for study sessions, with the real sign-in sheet, loopback listener, ID token checks and Keychain. The two use separate Keychain items. Release builds do not contain the fake. Add `-slowchecks` to keep a [check of a drawing](../docs/learning.md#checking-a-drawing-with-chatgpt) waiting, with time to look at it.

Add `-seed <scenario>` alongside `-demo` (Debug builds only; stripped from Release builds) to reset the local database and launch into a deterministic synthetic state for simulator playtesting: `empty` (clean first-launch tour), `v013-history`, `weak-topic`, `exam-tomorrow`, `open-work`, or `long-history` (~2,000 synthetic answers).

## Build and test

Run from `ios/`:

```sh
# Package and app tests, all against local fakes. Pass a simulator name to use another iPad.
./test.sh

# Compile for a physical iPad without signing
xcodebuild build -project Dendrite.xcodeproj -scheme Dendrite -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath DerivedData/release CODE_SIGNING_ALLOWED=NO
```

`./measure.sh` shows how long the main thread works after one answer, and for opening Today, with 20,000 made-up answers in a release build. An iPad can take longer. Aim for under 50 ms.

Keep simulator signing on for the tests. Without it, the Keychain test fails.

## Run on an iPad

Signing details are not in git. Create `ios/Signing.local.xcconfig`, which git ignores:

```
DEVELOPMENT_TEAM = YOURTEAMID
DENDRITE_BUNDLE_ID = your.registered.bundle.id
```

Then open the project, choose the iPad and run. Setting the team in Xcode's Signing tab instead changes the project file; do not commit that. Settle the bundle ID before anyone studies with the app: a different ID is a different app, with its own empty history and sign-in.

## Code map

| Folder or file | Role |
|---|---|
| `Study/StudyModel` | Saved history, settings, lessons and milestones |
| `Study/BackupModel` | Saving a backup, and checking one before a restore |
| `Study/RecallPlan` | What today's review offers, the forecast and their wording. The one source for every count |
| `Study/RecallSession` | Answering cards, in the daily review or [on one topic](../docs/learning.md#sessions-on-one-topic) |
| `Study/DrawingChecker` | [Sends one drawing to be checked](../docs/learning.md#checking-a-drawing-with-chatgpt). The prompt and the reading of the reply are `DrawingCheck` in the core package |
| `Study/TopicCatalog` | Topics to pick in Recall and Tutor, their search, and the ones used last |
| `Study/TopicMap` | Correcting topic connections, and what the tutor can use |
| `Study/ReviewReason` | Why a card is showing, and the reviews coming up |
| `Study/GuidedLessonModel` | [Guided lessons](../docs/learning.md#guided-lessons): loading them, the place in each, and answering |
| `Study/Lesson`, `Study/OperonLesson` | The two older lessons’ fixed text, answer keys and saved progress |
| `Study/TutorChat` | A tutor conversation: draft, messages and sending |
| `Study/TutorMemory`, `Study/TutorSharing` | [What the tutor is told about her](../docs/tutor.md#what-the-tutor-is-told-about-her), and her agreement to it |
| `Study/TutorModel`, `Study/LessonNextStep` | One older lesson’s answers and conversation, and what to do after it |
| `Study/QuestionChat`, `Study/TopicChat` | A conversation about one answered session question, or about one topic |
| `Study/Connectivity` | Whether the iPad is offline, so the chat can say so |
| `Study/Navigation` | Which screen is showing, and where Back leads |
| `Study/OpenWork` | What she left unfinished, for [Today](../docs/learning.md#what-today-suggests) |
| `Study/Tour` | [The feature tour](#feature-tour): its steps, and when it shows |
| `Study/WhatsNew` | [What’s new](#whats-new): what each update added, and who sees it |
| `Study/ExamPlan`, `Study/PrepGoals` | Practice exams, and the goals suggested before each |
| `Study/ExamScoresModel` | [Scores from practice exams](../docs/learning.md#practice-exam-scores): saving, what is typed, the wording, and when Today offers it. The limits and the format are in DendriteCore |
| `Study/ExamReportsModel` | [Importing a score report](../docs/learning.md#importing-a-score-report): reading the file, the page to check it, saving and the wording. `ReportPDF` and `ReportReading` in DendriteCore find the numbers |
| `Study/MistakeLogModel` | [Questions missed on practice exams](../docs/learning.md#mistakes-on-a-practice-exam) |
| `Study/SessionGenerator`, `Study/SessionPrompt` | [Makes source-checked questions](../docs/tasks/002-study-sessions.md) |
| `Study/TopUpModel` | [Adds those questions to the bank](../docs/tasks/007-question-top-ups.md), within a limit |
| `Study/TopUpLedger` | The switch and the limits, in a file outside the study data |
| `Study/TopicStrengthModel` | [Stronger and weaker topics, and videos to rewatch](../docs/learning.md#stronger-and-weaker-topics) |
| `Study/WeekModel` | [Your week and the short check-up](../docs/learning.md#your-week): saving the plan, skipping, swapping and opening. The rules are in DendriteCore |
| `Study/ProgressShare` | [The two files the student can share](#sharing-progress), built field by field |
| `Study/GapModel` | [Which topic to work on](../docs/learning.md#working-on-a-gap), and the open session on it |
| `Study/GapSession`, `Study/GapMaterial` | The steps of that session, and what was missed |
| `Study/NotebookModel` | [What the tutor remembers](../docs/learning.md#what-the-tutor-remembers): saving notes, and the question that comes back. The rules are in DendriteCore |
| `Study/NotebookNotes`, `NotebookWays` | The notebook's list with the notes the app makes, today's suggestion, and what she can do about each note |
| `Study/WorkedMistakes` | [Fix Pip's mistake](../docs/learning.md#fix-pips-mistake): which one is offered, her place in it (`worked.open`) and the steps. Reading the files is in DendriteCore |
| `Study/TeachExercise`, `Study/TeachPrompt` | [Teach Pip](../docs/learning.md#teach-pip): where it is offered, her place in it (`teach.open`), its request, and [what of a reply counts](../docs/tutor.md#teach-pip) |
| `Study/SavedPlaces` | Her places in unfinished exercises, as one list that keeps what it can't read |
| `Study/TutorOutlook` | Where she is and what to pick up, at the top of the Tutor page |
| `Study/GapPrompt` | [Its requests, and the checks on each reply](../docs/tutor.md#working-on-a-gap) |
| `Study/TodayStep` | [The one thing Today suggests](../docs/learning.md#what-today-suggests), and the question after a practice exam |
| `Study/PracticeChoices` | The order of topics on the session page, and its search |
| `Study/PracticeModel`, `Study/StarterBank` | [Study sessions on the question bank](../docs/tasks/003-question-bank.md). Hidden while no questions ship |
| `Views/Keys` | [Hardware keyboard](#hardware-keyboard): which keys work, and when a press counts |
| `Study/PassageModel`, `Study/PassageCharts` | [Science passages](../docs/tasks/009-passages.md): choosing, answering and results, and chart scales and descriptions |
| `Study/TimedSectionModel`, `Views/TimedSectionView` | [Timed sections](../docs/tasks/010-timed-sections.md): choosing, the clock, answering, results and review |
| `Views/` | Garden screens. `Theme` has the colors and type, `MoleculeView` draws structures, `DrillViews` has equations and pathways |
| `SignIn/SignInFlow`, `OAuth`, `IDToken` | Sign-in steps, OAuth requests, ID token verification |
| `SignIn/CallbackReceiver`, `LoopbackServer` | Sheet and `127.0.0.1` callback |
| `SignIn/TokenVault`, `SecretStore` | Refresh, disconnect, Keychain |
| `SignIn/Inference`, `Transport` | Models, streaming, network access |
| `SignIn/DiagnosticLog`, `Failure` | Copyable log and error text |
| `SignIn/MockProvider` | Fake provider for tests and `-demo` |

The amino acid and functional group decks with their drawings, and the [equations and pathways](../docs/tasks/008-equations-pathways.md), are bundled from [`curriculum/`](../curriculum). So are the topic names, the [starter questions](../curriculum/questions.md), the [fact cards](../curriculum/cards/README.md), the idea tags, the [guided lessons](../curriculum/lessons_guide.md) and the [passages](../curriculum/passages.md). The lessons and passages stay in their own folders in the app, because one lesson shares its file name with the amino acid deck. To change a drawing, edit and run `make_structures.py` (needs RDKit), then run it again with `--check`.

Topic search is `Syllabus.search` in the core package. The words it knows besides topic names, such as "Krebs cycle" or "blood sugar", are in [`curriculum/search_words.json`](../curriculum/search_words.json): `topics` has each topic's own words, `courses` those of a whole exam discipline, and `shared` lists the words that are meant to be on several broad topics. An exact match always comes before a loose one, and a word of 5 letters or more may have one typo. After a change, run `python3 fixtures/check_search_words.py` and the package tests, which try the searches in [`fixtures/topic_searches.json`](../fixtures/topic_searches.json) and [`fixtures/blind_searches.json`](../fixtures/blind_searches.json). The second list was written without seeing the words: when one of its searches fails, change the words, not the list. The app builds the index in the background when it opens (`TopicCatalog.prepareSearch`), because that takes longer than a letter typed may. Screens that list only broad topics pass `broadOnly: true`. **Browse cards** shows the cards of the topics it finds after the cards that contain the words.

## Hardware keyboard

The **Study** menu lists the keys of the page that is open: hold Command on iPadOS 17 and 18, or open the menu bar on iPadOS 26 and later. **All shortcuts** there, or Command-/, lists those of every page. When you change a key, change `ShortcutList.groups` too.

| Where | Keys |
|---|---|
| Any page | Command-1 to 4 open Today, Tutor, Recall and Progress. Command-F opens topic search, except during questions, cards and guided lessons. Command-[ goes back. Command-/ lists all shortcuts |
| Topic search | Up and down arrows choose a result, Return opens it |
| Question, short check-up, guided lesson | 1-4 or A-D choose, Return checks, then Return or Space goes on. Escape stops |
| Science passage | The same, except Escape. Up and down arrows scroll the passage, and Command-[ leaves it with its place kept |
| Timed section | 1-4 or A-D choose, Return goes on. P and N go to the previous and next question, F flags, L opens the list. Up and down arrows scroll the passage |
| Going over a timed section | P and N, and the arrows as above. Escape goes back to the results |
| Your week | Return opens the first thing today that isn't done |
| Recall card | Return goes into the field, and from there checks the answer. It shows an answer that isn't typed. 1-3 rate it. Return or Space goes on. Escape leaves the field, then stops |
| Putting steps in order | 1-9 pick a step, up and down arrows move it, Return checks |
| Work on your gaps | 1-3 send a quick reply, Command-Return sends what is typed, Return does the main button. Escape stops a reply, then closes. Questions work as above |
| Explaining a topic | Command-Return sends what is typed, Return opens how it went, and then leaves. Escape stops a reply, then goes back |
| Older lesson | 1-4 or A-D answer, Return goes on |
| Today, a topic, a report | Return does the main button |
| Tutor chat | Tab goes to the text, Command-Return sends or stops, Escape stops |
| Tour | Return goes on, but not past the date. Command-. skips, Command-[ goes back |
| Practice exam scores and reports | Return goes to the next field, Command-Return saves, Escape closes |
| Sheet | Escape closes it |

A page passes its keys to `.keys(_:shown:)`, and `Keys.press` decides whether a press counts. Keep these rules when you add one:

- While she types in a field, a key without Command belongs to the field. Escape only leaves the field.
- A held key counts once, and a key does nothing until the page has been there for a moment. So nothing she hasn't read is passed by holding Return. Two presses of one key within 0.7 seconds count as one.
- A key that grades at once passes `grades: true` and never repeats, even on the next question. Only a choice she can still change may repeat, and only on the question where it was pressed.
- Outside the field, no key grades what she typed: Return only goes back to the field.
- Escape only stops or leaves. It never sends, and each key checks again when pressed that it still applies.
- iPadOS keeps plain arrow keys from the menu, and no unit test shows it. `KeyProbe` takes up and down itself while nothing has the cursor. Try a new key in the simulator.
- A page under a sheet or an alert gets no keys.
- Nothing that first sends her data has a key: not **Agree** to what the tutor gets, nor **Start with your tutor**, and not **Check my drawing** or its question.
- In a timed section, no key ends it, leaves it, or hides the clock. **Start section** has none either, because the clock can't be paused. Escape doesn't end a passage, since that would use up its other questions.
- Nothing that skips or swaps part of the week has a key.
- Nothing that deletes, hides or confirms the exam date has a key, nor do **Show answer** on a typed card, which counts as a miss, and **I was right**.

## Feature tour

`Tour.features` lists the steps: settings in their real controls, then what the app can do. To change it, edit that list. What later updates add is in [What’s new](#whats-new).

- **Shows** when the app opens, until it is finished or skipped: on a new install, and once for someone who updates with data. A restored backup always starts it again, whatever the backup says. Profile → **Show the tour** replays it. Nothing else brings it up, so it can't interrupt a lesson or session.
- **Resumes** at the step she left. Each setting is saved as she changes it, by the same code as in Profile and Practice exams. The MCAT date is saved only when she confirms it.
- **Steps aside** when she opens a screen from it. A bar leads back. Doing so from the last step finishes the tour, so the next launch opens on her work. **Done** on the last step leads to Today.

**An update's own tour** (`Tour.notebook`) is shorter and opens once for someone who finished the first tour and hasn't seen that update's notes. Its last step lists whatever else is new. Finishing or skipping it marks the notes as seen, so the card on Today doesn't repeat them. Its place isn't saved. Someone who has just finished or skipped the first tour in the same version, as after restoring an older backup, doesn't get it: the card on Today has the notes. `RootView` starts it, never over a timed section.

The first tour's place is the setting `tour`. It also holds which updates the app had when she finished it. Erasing all data keeps only these two.

## What’s new

After an update, one line at the top of Today, **New in this update**, opens a page on what was added, with a way to each. It goes once she opens or closes it. Profile → **What’s new** always has every set.

- **Who sees it:** someone who opened the app before the update, once the tour is finished or skipped. On a new install the line is **More you can do**, after the first tour: what the tour leaves out, without changes that mean nothing to someone new (`WhatsNew.changes`). After skipped builds, all the new sets are on one page.
- **After a restore** the tour comes first, then any set that was seen neither in the backup nor on this iPad. Nobody counts as new after a restore. Erasing keeps what was seen.
- **Saved** as the setting `whats-new`, by the ID of each set, so never change or reuse an ID. A damaged value shows the sets once more.

`WhatsNew.released` lists the sets that show, oldest first. To add one for a build, write it in `WhatsNew.swift`, check each line against the code, and add it to the end of that list.

## Sharing progress

Profile → **Share your progress** lists what is included, then opens the iPad's share sheet with two files made on the spot. She picks where they go. The app fills in no address, sends nothing by itself, keeps no record of it and has no reminder. Its copies are deleted when the sheet closes, and when the app opens. While some of her records can't be read, it makes no files and says so, because what is missing would count as zero.

| File | Holds |
|---|---|
| Text | Days used, time in study sessions, results by topic, reviews due, features used, exam mistakes by section, topic and reason, and items marked as looking wrong, including ones ChatGPT wrote, with their ID, text and her optional note of up to 500 characters |
| JSON, `version` 1 | The same, with each answer's day (science passages included), kind, topic, item ID and result (as in the session's report, so a right answer after seeing it that day is `rightAfterSeeingIt`), each session's day, topic, chosen and spent time, whether it was finished and whether it was a short check-up, each timed section's day, section, time allowed and spent, how many questions counted and how many were right, each logged lesson's day and syllabus topic, and which exam each mistake was on, by order among all her exams |

Left out: tutor chats, drawings, what she typed as answers, topic titles she made up, exam names, dates and notes, practice exam scores, results by subject and imported score reports, her name, the tutor's name, the MCAT date, the plan in Your week with what she skipped or swapped, what the tutor remembers, and anything from sign-in.

`SharedProgress` is the whole list of fields. It is filled in one by one, never from the database as a whole. Each line of `ProgressShare.included`, which the screen shows, names the fields it stands for. To add a field, add it there and to the table above, or a test fails.

- **IDs** are shared only if they ship with the app, or are the random ID of a question ChatGPT wrote. A restored file could hold any text there.
- **Results** leave out answers to what is hidden, marked as wrong or withdrawn. Those days still count as days used.
- **Notes** that can't be read, or come from a newer version, are left out and never overwritten.
- **Speed:** the records are copied on the main thread, and read and written off it, when the screen opens and again on Share.
- **"Features used"** counts only records the app already keeps.

## Stored data

Study history, settings, drafts, ink and conversations are in one SQLite file in the app's Application Support folder. They are included in the iPad's own backups. Deleting the app erases them. **Erase all study data** clears them and keeps the ChatGPT connection.

Profile → **Back up and restore** saves all of it to one unencrypted `.dendritebackup` file, a compact SQLite copy without the Keychain, UserDefaults or the log. To leave conversations out, change `StudyBackup.includesConversations`. An open tutor session on a gap is then left out too. Restoring checks and migrates a private copy of the chosen file, asks, then replaces everything in one transaction. It never merges. A file that is damaged, over 200 MB or from a newer app version is refused, and any failure leaves the data unchanged. A migration that adds a table or column must also add it to `Schema.contents`.

Practice exams and their goals are one setting, `exam.plan`, with a version number. What a goal is about is the text in `place` (`GoalPlace`). A version that does not know one keeps the goal but cannot count or open it. For a suggested goal, `isTicked` means it was finished once, so it stays finished, unless `isLowered` says it was finished with fewer than it first asked for. The app ships with none. The MCAT date is separate, in the preferences. A plan that is damaged or from a newer version is left as it is until the student chooses to start a new one. Logged mistakes are in their own tables (`v6-exam-mistakes`), so they outlast the plan. The exams she chose not to log are the setting `today.examLogDismissed`. Unfinished entries are the setting `mistake.drafts`, so backups hold them, like the tutor's drafts.

Practice exam scores are the setting `exam.scores`, with a version number, and not part of `exam.plan`. So an older version of the app that opens a newer backup keeps the plan and doesn't look at the scores. Each result has its own copy of the exam's name and day. Scores that are damaged or from a newer version are left as they are until she chooses to start over. What is typed but not saved is `exam.scoreDrafts`, and the offers she closed are `today.examScoresDismissed`.

Imported score reports are the setting `exam.reports`, with a version number, so an older version of the app leaves them alone. Section scores and separate subjects from a report are in `exam.scores` only, and both are saved in one step. Reports that are damaged or from a newer version are never overwritten: starting over moves them to `exam.reports.kept.1` (up to 9). The PDF is read where it is, and no copy of it, its text or its name is kept or logged.

The place in each unfinished guided lesson is the setting `lessons.open`, the place in an open passage is `passage.place`, and the clock and place of an open timed section are `timed.place`. Your week is the setting `week.plan`, with a version number. A plan that is damaged or from a newer version is copied to `week.plan.kept.1` (up to 9) before a new one is saved, and the page says so.

Notes on marked items, for sharing, are the setting `share.notes`. Backups hold them too.
Work on a gap is settings too: the open session with its conversation (`gaps.open`), what she is typing (`gaps.draft`, `gaps.sideDraft`), topics finished today (`gaps.finished`), and when she went over each question or card, also in a passage, a report or a timed section's review (`gaps.discussed`). Its answers are ordinary session answers.

What the tutor remembers is the setting `memory.notebook`, with a version number. One that is damaged or from a newer version is left as it is, and the page says so, until she chooses to start a new one. Then the old one is copied to `memory.notebook.kept.1` (up to 9). What she decided about the app's own notes, with the answers each dismissal covers, is `memory.notebook.choices`, apart, so a version without it still opens her notebook. That version keeps it in backups.

The Keychain holds the tokens, granted scopes, host ID, issued client ID and account subject. Items are device-only and do not sync. The email and name claims are not stored separately, but the retained ID token contains them. **Disconnect** removes the tokens and keeps the identifiers, so the next sign-in reuses the registration. iPadOS may keep Keychain items after the app is deleted, so disconnect first.

The switch and limits for question top-ups are in a separate file, `TopUps/topups.json`, that no backup includes. Restoring leaves it alone, and erasing or signing out only turns the switch off.

A question top-up sends the topic, Dendrite's own cards on it and prompts already in the bank, then the new questions to be checked. A question in one of the two lessons with a chat sends the conversation, the lesson's subject, the tutor's name and style, any attached screenshot and up to three notes from the study history. Those notes leave out answers in guided lessons, which send nothing themselves. From a study session it sends the practice question, its topic, options, answer and explanation, the student's answer and whether they used a hint instead of the notes. A topic chat sends only the topic's name, its conversation, the tutor's name and style, and any attached screenshot. Working on a gap sends [what its start page lists](../docs/tutor.md#working-on-a-gap). Once she has agreed, all of these also send [what the tutor remembers](../docs/tutor.md#what-the-tutor-is-told-about-her), and no longer the tutor's name. That she agreed, and on which sign-in, is the setting `tutor.sharing`. Without it, no gap session starts with the tutor.

**Check my drawing** sends a picture of that one drawing, what the card asked, and Dendrite's own answer: its name, structure and rule. Nothing else goes with it, and the first time the app says so and asks. It goes to `gpt-6.1-terra`, or to the tutor's model if that isn't offered. That she agreed is the setting `drawing.checkConsent`. No other ink is ever sent.

The log takes only fixed text, numbers, and codes whose shape was checked. An unfamiliar provider code can therefore show as `unrecognized`.
