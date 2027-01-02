# Evidence and review

Store three layers separately. Curriculum nodes have stable IDs, aliases and section tags. Directed edges have explicit predicates. Append dated observations with source and optional correction links. Recompute derived estimates after corrections. Student deletion overrides event retention.

| Observation | Interpretation |
|---|---|
| Lesson marked complete | Exposure only |
| Correct with hint or after reveal | Assisted practice |
| Independent first answer | Evidence for that skill and format |
| Delayed independent answer | Retention evidence |
| High-confidence error | Possible misconception, verify before labeling |
| Drawing self-grade | Self-report. Schedules that drawing, but never counts as scored performance |

Context builder starts at the selected concept, retrieves one-hop neighbors and ranks by relevant prior attempts, recent exposure and unresolved errors. Use up to three prior observations with IDs. If none qualify, omit personal claims. Show the reason for a recommendation and allow dismissal or correction.

For factual recall, use stable cards per concept, direction and skill. For the first prototype, bring every reviewed card back: 1 day after a first independent success, then 3, 7, 14 and every 30 days, each counted from the day a due card was answered independently and correctly. An early success changes nothing. Retry misses after 3 other cards of any kind, ahead of other due reviews, and check them the next day; the spacing then restarts. For later scheduling evaluate FSRS using persisted review timestamps and ratings. Keep pending items across restarts. Avoid treating exposure, a reveal or a skipped question as success.

## What Today suggests

Today shows one main suggestion. It is the first of these that applies, worked out each time by `TodayStep.next`:

1. **An open [timed section](tasks/010-timed-sections.md).** It fills the screen, so Today normally isn't seen before it ends.
2. **Whatever she left unfinished:** a study session, recall on a topic, the daily review, a passage, a guided lesson, an older lesson or work on a gap. Only what she last opened today or yesterday counts, and the latest comes first (`OpenWorkModel`). Older work waits under Jump back in. On a practice exam day and the day after, this point is skipped.
3. **An open study session.** Only one can be open, so nothing else can start until it is finished.
4. **A practice exam to log**, from the exam's own day until she logs one missed question, says "No thanks" or two weeks pass. Only the latest exam taken counts. An exam moved to another day asks again.
5. **Missed questions that are due**, all of them in one review across topics.
6. **A lesson she started** and has not finished.
7. **Today's review**, when a card of any kind is due. New cards alone don't count.
8. **The gene expression lesson**, if she has not started it.
9. **What follows that lesson** (`LessonNextStep`): questions on one of its topics, or else the operon lesson. A topic with a session finished today, and at least one answer in it, is passed over until tomorrow.
10. **Any topic with new questions**, or else Recall, to pick a topic.

One quiet line can come right below the suggestion: the offer to [add practice exam scores](#practice-exam-scores). Today's review has its own card below when it isn't the suggestion. Then comes today's part of [Your week](#your-week), which is the one place on Today for extra work, such as [work on a gap](#working-on-a-gap). The other ways in are short rows: recall, questions or the tutor for one topic, up to three other things still open, and the topics used last. The lessons in points 6, 8 and 9 are the two older ones on gene regulation.

## Working on a gap

One weak topic at a time: find the mix-up, fix it, then answer new questions without help. The app picks the topic, runs the steps, grades and sets the label. [The tutor](tutor.md#working-on-a-gap) only writes the text of a step.

**Which topic.** Any topic that needs work, with something to go over and a question left. Missed [passage questions](tasks/009-passages.md) count for the label but make no sense without their passage, so they are neither gone over nor sent. A topic missed only on passages isn't offered, and otherwise the offer says how many were left out. [Your week](#your-week) plans it, the lowest share right first, and **Not today** there hides it until tomorrow. Progress and the topic's page in Tutor offer it at any time. They also offer a topic missed on a practice exam with too few answers for a label, and ask up to 3 new questions first. Your week gives such a topic its lesson, a study session or recall instead. A topic finished today isn't offered again that day.

**Equations and pathways.** A problem, an enzyme or an order she missed is gone over like any card. So is an equation or a step's controls she last rated "Missed it", although her own ratings never count for the label. A problem or an order is left out unless the app knows [which numbers or steps she had](tasks/008-equations-pathways.md#working-on-a-gap). She gets the words of now, and her old answer only if the app knows it was for exactly those.

**Ways.** With the tutor, with the topic's guided lesson, or going over what she missed alone. The last two work offline and signed out. She can leave the tutor for the last one at any step.

**New questions.** Up to 3 that she has never used, none of them from a passage or a [timed section](tasks/010-timed-sections.md): first on the same idea as the one she missed, then on other ideas she missed, then any on the topic. Ideas come from `curriculum/ideas/`. Without tags, any question on the topic will do. Her first checked answer counts like any other.

**What changes in her record:**

- What she went over is held back until the next day, also in the daily review and its retries. Its due date stays. A right answer to it that day doesn't count: not for the label or the review, and not for a recall session's score, "Answered right, without help", the recall milestone, a goal, or a drawing or molecule that waits for its names. She can still practice it. A wrong answer counts as usual. `Discussions.holds` is the one rule for this. An equation's other card waits with it, and so does a step's enzyme after its controls, because their answers were in view too. A lesson holds nothing back, because it doesn't show what she missed.
- A new question she gets right comes back once after a week, to check that it stuck. This is on top of the topic's two checks.
- The label moves only by [the usual rules](#working-out-a-label-by-hand). Talking with the tutor never changes it.

**Saved** at every step, as the setting `gaps.open`, so it continues after a relaunch or a restored backup. After an update, what she goes over alone has the new words of an equation or pathway, at the same place. A conversation with the tutor stays as it was until the next request, which [has the words of then](tutor.md#working-on-a-gap). Only one can be open, and none can start or ask questions while a study session is open. During a timed section it waits: nothing starts or is sent, and what she had just asked goes out when she is back on its page. If a study session is waiting for an answer to something she is going over, the page says to finish that session first instead of showing the answer.

## What the tutor remembers

**The tutor’s notebook**, with the name she gave the tutor, is the first card in Progress. It holds what to come back to, and ways to work on it. Two kinds of notes are in it, with rules of their own in DendriteCore:

- **Hers** (`MixUpNotebook`): mix-ups she confirmed or wrote. They are saved.
- **The app's** (`NoticedRecord`): what it noticed in her answers, practice exams and score reports. They are worked out again each time and never saved. Only what she decides about them is (`NotebookChoices`): which she removed, and her own words for them.

No model writes any of it. No note changes a label, a count or a plan. If she lets it, the tutor is [told part of it](tutor.md#what-the-tutor-is-told-about-her).

### What the app notices

| Note | When it appears | Working on it | Sorted out or gone |
|---|---|---|---|
| **Maybe**: a guess at a mix-up, "You may think…" | She last got at least 2 different questions or cards on the same idea wrong, without help. One miss says little, because no wrong choice is marked with the mix-up it shows | | Gone once she gets one on that idea right. "Yes" makes it a note of hers |
| Cards she keeps forgetting, one note for each topic | She missed the same card on at least 3 days, without recalling it on 2 days in a row in between | She recalled one of them the last time | Sorted out once each is recalled on 2 days in a row. Listed for 14 more days |
| A topic | It is one of the [topics to work on](#what-to-work-on) | She took its lesson or logged one after the first miss that still stands | Gone once the topic is off that list |
| A broad area | It is one of the lowest areas of her score reports, and the app has questions on a topic in it that has no label yet. It names no topic, because a report can't say which one needs work | She answered a question on it since the import | Gone once there is nothing left to find out |
| How she takes exams | At least 2 questions of the latest exam she logged are "Ran out of time", or at least 2 are "Misread it" | She did a passage or a timed section after that exam | Gone when a later exam doesn't show it |

Only the first answer to a card on a day counts, and only a graded one: a card she typed, a short answer, or one she had to have shown. Her own "Missed" on a card she rates herself doesn't. A card she marked "I know this already" is left out of the note.

**Not me** and **Delete** are remembered with the answers, mistakes or report behind the note, not with a day, so a clock that was wrong changes nothing. Those never bring the note back, and she can undo it while it is on screen. A note deleted in the first version of the notebook counts too, with every answer up to the update. One that wasn't tied to a question or card left no trace there, so a guess on its idea can still appear. New ones can: 2 new misses on the idea, 3 new days of misses on a card, 2 new misses or a new exam mistake on the topic, a new report with the area (the same one imported again isn't new), or 2 new mistakes of that kind. Deleting a mix-up removes the guess about the same idea too.

**The list.** A mix-up that can be checked with a new question now comes first. After that the kinds take turns, so none fills the page: topics, guesses, cards, exams, her other mix-ups, areas. The page shows 10 open notes and keeps the rest under "more notes", because a notebook of everything names nothing. The card in Progress shows 3. Its dots, one for each note by section, also keep what was sorted out in the last 30 days.

**Ways to work on a note** are only those that can start now (`NotebookWays`), one suggested and the rest under "Other ways". An area asks one question on each of its topics that has no label. A timed section is offered only if there are enough unused questions for one.

While the app is open, the page keeps its filter, the open note and the lists she opened, so a lesson leads back to the same place.

### Mix-ups she confirmed or wrote

**Where they come from.**

- [Work on a gap](#working-on-a-gap): the tutor's guess, only when she says yes. If she stops the reply or leaves, and then says "Not quite", the note goes again, unless she changed it herself: her changes stay. After "Not quite" nothing is saved, and the last page offers **Write your own note**.
- A **Maybe** in the notebook or in Your week, only when she says yes.
- Her own, with a topic and, if she likes, the part of it. Without a part, only practice on the topic can come back.
- Not guided lessons, yet. Each has one `mix_up` line, but its questions don't say which wrong choice shows that mix-up, so the app would have to guess. Marking those choices needs the same check the lessons had. `Author.lesson` is ready for it.

Notes on the same question or card are joined, and wording she changed stays. Deleting a note also keeps its question or card from bringing one back, until she writes one on it herself. If she moves a note to another topic or idea, its answers no longer count, and one that was sorted out opens again. New wording alone changes neither. At most 12 are open. One more moves the note that has been open longest to **Older notes**: kept, not asked about, and she can open it again.

**Coming back.** An open note comes back after 3 days, then 7 days after the next try, then 14. One note a day at most, the one due longest first, with its reason, and **Not today** hides it until tomorrow. It is one question she hasn't seen: on the same idea (`curriculum/ideas/`) as the question or card. If the note or the question has no idea, the same subtopic will do.

| Her answer | The note |
|---|---|
| Right, without help, on a new question on the same point | Sorted out, with the day. "You got this right in a new question." She can open it again |
| Wrong | Stays open and comes back later |
| On the same topic only, because nothing closer is left | Practice. Stays open and comes back later |
| Right or wrong with a hint, after seeing the answer that day, or to a question she had seen | Nothing changes |

The same counts in a study session, a timed section that has ended or the new questions after work on a gap, once the note is due. Practice on the topic counts only when it was asked for the note. The answers are ordinary ones, with the usual reviews and [labels](#stronger-and-weaker-topics). The notebook is worked out from them again each time, so a crash loses nothing. Hiding a question takes its answer out, and the note opens again. If a question is withdrawn, its note and what was sorted out stay.

**In Your week** it takes one minute of today's 30, set aside before the other items, and only if the daily review and the questions due again leave it. It isn't one of the day's two items. On a day without one, a single suggestion from the notebook takes its place: a guess to say yes or no to, or else up to 5 cards she keeps forgetting, the same ones all day, without any she puts away. After **Not today**, or once she deletes the note, nothing else is suggested that day. It isn't the same one two days in a row if there is another.

**On a topic's page in Tutor** one line shows the first open note on that topic, if there is one.

**At the top of the Tutor page** are her next practice exam or the MCAT, the topic she last worked on, and one thing to pick up: what she left unfinished since yesterday, then the first thing in today's plan that isn't done, then the daily review.

### Fix Pip's mistake

A made-up student, Pip, has worked a problem and gone wrong at one step. She finds the first wrong step, says why if she likes, sees the answer put right, and then answers a new question on the same idea alone. About 3 minutes, offline. The problems are in `curriculum/worked-mistakes/`, each on one idea.

- **Where.** On a note whose idea has a problem she hasn't done, suggested before the other ways. On a **Maybe** it is a second button beside Yes and Not me. Also in "Practice this topic" on a topic's page in Tutor. Without a problem to do there is no button. **What’s new** and the update's tour open such a page at the button: the topic of the one she left, or else of her last answer, or else the one she opened last, or else one in her notebook, or else the first that has a problem. Once all are done they open the Tutor page.
- **What counts.** Only the new question, as an ordinary answer in the same store, with the usual reviews and [labels](#stronger-and-weaker-topics). The step she taps and what she says are never graded, sent or saved as an answer.
- **The right version can't be skipped.** The new question opens from it.
- **The note** is "Working on it" once she has seen the right version since the note was made. The question can sort the note out by the same rule as any other new question on that idea: right, without help, and only once the note is due. The note must have been due when she first saw the question, which is saved apart from her answer: one that waited on screen or in a saved place for days comes too soon after the explanation, so the note stays open. Meeting the question again in a later review is not work on a newer note. The result names the note she started from while it is still about this idea.
- **Seeing the right version holds nothing back**, like a lesson. It isn't a question she missed, and the new one is about another situation. The new question follows the usual rule for an answer she has seen that day.
- **Each is done once.** Until then its question is offered nowhere else and isn't in any count of new questions or a timed section. Afterwards it is an ordinary question, due again by the usual rule.
- **Leaving keeps her place** and her words, on the iPad and in backups, and the same button goes on from there. Several can be open. The words are deleted in the same write that saves her answer, and any left behind by an older version go at the next launch. A place for a problem that no longer ships goes too. A place this version can't read stays as it is until its question is answered, and costs no other.
- **The name** is set in Profile: Pip, or any other. It is in backups and never sent to ChatGPT.

### Teach Pip

She explains a topic to Pip, who asks about what she left out, up to four times. Then she sees which points she covered, which only after Pip asked, and which are missing, each with the right version and a way to the lesson. About 5 minutes, on three topics so far. The points and questions are in [`curriculum/teach/`](../curriculum/teach/README.md), all from the topic's lesson.

- **Where.** In "Practice this topic" on a topic's page in Tutor, and as the last way on a notebook note of that topic. It needs her ChatGPT: without it there is no button, except for one she already started.
- **Nothing counts.** It changes no answer, label, note or plan, and isn't shared with her progress.
- **Who decides.** ChatGPT only says which points her words make, which they contradict, and which question fits next. [The app checks that](tutor.md#teach-pip). Every question and every right version is ours.
- **Something wrong.** Pip never agrees with it. Pip quotes it and asks about that point next, or says that it will be checked at the end. Only something she says later puts it right.
- **No reply** costs her nothing. She can try again, go to the next question, change what she wrote or see the points. Nothing is asked again by itself.
- **Stopping** works at any time, also before she writes anything, and sends nothing. The app asks first if that would throw away something she hasn't sent. Leaving keeps her place, on the iPad and in backups (`teach.open`), one for each topic.
- **Her words** are kept only until she sees the points. Then they are deleted from the iPad, and if that can't be saved, it isn't over. A backup made before can still have them. A message that can't be saved isn't sent. Nothing opens while her place can't be read, and a place from a newer version stays as it is.

## Guided lessons

Every topic but Functional groups has one, on its pages in Tutor and Recall. It has a few steps that each teach one idea and ask about it, then two or three questions on her own. Everything in it is on the iPad and works offline and signed out. Taking one sends nothing, and the notes an ordinary tutor chat gets leave its answers out. If she later works on a gap with the tutor, the last questions she missed are shared like any other missed question, with her answer and the right one, and only once she has agreed to [what the tutor gets](tutor.md#what-the-tutor-is-told-about-her).

- **A step** goes on only after a right answer or **Show answer**, which appears after the first wrong one. A wrong choice is crossed out and she can pick again. **Back** shows earlier steps as she left them.
- **On her own** there is no hint or answer before her first answer, and no way back to the steps. Only that first answer [counts](#which-answers-count).
- **Saved** as she goes: her place, the choices she tried, and the hints and answers she opened. Several lessons can be open at once. Finishing one clears its place, so it starts fresh the next time. If she repeats it the same day, its last questions don't count again, and one she has just gone over doesn't count either. The end page says so.
- **Its cards** join the daily review when she taps **Start cards** at the end. Cards she hid or skipped stay out.

Gene regulation also keeps its two older lessons, with their own chat, ink and saved progress. They aren't in the new format: one has questions with two or three choices, and practice exam goals and Today point to both.

## Self-rated drawings

The student draws a side chain or a functional group, compares it with the reference, then marks it. The saved ratings set the schedule, using the typed cards' intervals:

| Rating | Comes back |
|---|---|
| Got it, when due | After 1, 3, 7, 14, then every 30 days |
| Got it, early | No change |
| Partly | The next day; intervals start over |
| Missed it | After 3 other cards, then the next day; intervals start over |

Progress shows the latest rating of each drawing and labels it as the student's own.

### Checking a drawing with ChatGPT

When the student is signed in and online, **Check my drawing** asks a ChatGPT model whether the drawing looks right. The example shows beside it at once.

It uses `gpt-6.1-terra`. If the plan doesn't offer that, it uses the tutor's model, which may be slower. If that is a small one, such as `gpt-6-luna`, the app says checking isn't available and sends nothing.

| The reply | What is preselected |
|---|---|
| Looks right | Got it |
| Looks wrong, one difference in a side chain | Partly |
| Looks wrong, more differences or a functional group | Missed it |
| Can't tell, or an answer that contradicts itself or gives no reason | Nothing |

- It is a suggestion. She confirms or changes it with one tap, and only her own rating is saved. The reply is never stored, scored or counted toward topic strength.
- Each check is one tap and one request. It is stopped 20 seconds after the drawing is sent, or after 10 if it can't be sent, and never repeated or queued. She can rate or cancel at any moment. Without an answer, one line says why and she rates the drawing herself.
- Rotated, mirrored, condensed or messy drawings are fine. Side chains are asked for at physiological pH, so their charge counts.
- On 2026-12-31 the real prompt was run on 220 computer-made drawings it was not tuned on, two right and two wrong for each card. `gpt-6.1-terra` passed 3 of 110 wrong ones and rejected 1 of 110 right ones. `gpt-6-luna` passed 20 and rejected 14, so it is not used. No real handwriting was tested.
- Its weak spot is carbons drawn as bare lines: it passed a phenylalanine without its CH₂ and a leucine one carbon short.

Any other self-rated card must use the same rule: `SelfGrade.outcome` in DendriteCore, with `ReviewQueue(reviews:)`. [Fact cards](tasks/004-fact-cards.md) do.

## One daily review

Fact cards, amino acids, functional groups, equations and pathways share one queue, `CardSchedule`. Today, Recall, Progress, the forecast and the practice exam goals all count from it. Joining the queues changed no stored answer and no due date.

| Kind | Core cards, which come up on their own | Others |
|---|---|---|
| Facts | 786 | Browsed, and added one by one |
| Amino acids | All 80: 20 structures, 40 codes, 20 drawings | None |
| Functional groups | 27 groups to name and to draw, and the 14 molecules made only of those | 8 groups and 1 molecule, in topic sessions |
| [Equations and pathways](tasks/008-equations-pathways.md) | None | 249 cards. Each joins the reviews once she has answered it. |

- A drawing waits until its name was typed right once, and a molecule until all its groups were.
- Once she answers a card for one of the 8 other groups, that group's cards join her reviews. The other molecule joins once all its groups were named right.
- In a molecule, one wrong or missing group makes the whole card a miss. She names each kind once, however many there are.
- The next card is on another topic than the last one when possible.

### Sessions on one topic

She can practice any topic at any time. A session takes the cards that are due first, then new ones with the core ones first, then those seen longest ago. A mix takes turns between the exercises, and a card never directly follows one that gives its answer away, as far as possible.

| Answer in a topic session | Effect on the daily review |
|---|---|
| Right, and the card was due or new | The same as in the daily review |
| Right, and the card was not due | None |
| Missed, due or not | Comes back after 3 other cards, then the next day; intervals start over. A card that wasn't in the reviews joins them. |

An answer to a card that wasn't due doesn't use up the daily 30 minutes either.

## Daily load

Each day has about 30 minutes for cards (`CardSchedule.dailySeconds`). Times are guesses, not measurements:

| Card | Review | New |
|---|---|---|
| Typed fact, name or code | 20 s | 40 s |
| Rated fact, drawing, or groups in a molecule | 40 s | 60 s |
| Enzyme of a step | 20 s | 40 s |
| Equation, or what controls a step | 40 s | 60 s |
| Steps in order | 60 s | 80 s |
| Problem to solve | 90 s | 110 s |

The time is filled in this order:

1. Cards missed today, and facts she added today. The day's limit never holds these back, so a day can run a few minutes over. A card she [went over](#working-on-a-gap) waits until the next day.
2. Due reviews, the most useful first: days waited divided by the card's interval, highest first. One day late matters more after 1 day than after 30. On a tie, missed cards come first.
3. Facts she added on an earlier day.
4. New core cards, only if nothing above is waiting. At most 25 a day, and none on a practice exam day, the day after, or in the 14 days before the MCAT.

Reviews that don't fit wait for the next days, and Coming up shows them there, cards and questions counted apart. Their due dates and past answers never change. She can always ask for 10 more.

**Order of new core cards** (`CardOrder`):

1. **Topics that need work.** They supply every second new fact, or every third when such topics are in four or more content categories. A topic is one of these if its [label](#what-to-work-on) is "Needs work", or if a practice exam showed a gap that isn't [made up for](#exam-mistakes). Weak topics take turns, starting with those that have had the fewest cards. Too few answers means neither weak nor strong, so such a topic waits in the groups below.
2. **Lessons she has logged**, with their narrower topics, matched by topic or by the words in the title. They come first among the other facts.
3. **Importance.** Within a category, topics take turns, and in each turn the more important topic goes first. Importance is the number of core facts a broad topic has. It is the curriculum's own judgment of how much there is to know, not a statistic about the exam, which the app doesn't have.

Groups 2 and 3 are each spread so that every content category, and so every exam section, moves at the same pace. One weak subject can take half of the new facts, never all of them. Turns carry over from one day to the next, so the others also get theirs when there is room for only one new fact a day. Cards she has met, skipped or hidden use up no turn.

At most one in three new cards is a structure, until the facts run out. If one of the two structure topics needs work, it takes its turns among the structures in the same way. Otherwise amino acids and functional groups alternate, with logged lessons first.

**Nothing moves during the day.** The list of weak topics is worked out once a day, from what was recorded on earlier days, and kept until midnight in the `recall.weakTopics` setting. An answer today, or a change to an older exam mistake, counts from tomorrow, also after a relaunch. A backup brings its own list. If the mistake log or the question bank can't be read, the list stays empty and isn't kept, so it is worked out as soon as they can. Logging a lesson still changes the order at once.

Weak topics only decide which new cards come. Which reviews come first, and which wait, doesn't depend on them, and due dates and past answers never change.

**What the app promises.** `CardForecast` plays the days ahead with these rules, in the same order, and her rhythm over the last three weeks: how long she practices on a day, and on what share of days. It gives the number of core cards she would meet and what comes first, never fewer than she has met, and says "every core card" only when it reaches them all. Without an MCAT date the screens ask for one.

- **Gaps:** the longest gap counts only as long as the second longest. One break changes nothing, however long, and gaps that keep coming back, such as weekdays without practice, count in full.
- **Little data:** until there are three days with practice, full 30-minute days make up the missing ones, and the number is called a first guess.
- **Being right:** her own rate, which starts at 85% and is fully hers after 40 answers.
- **Wording after a break:** when a gap is four or more days longer than usual, the text says "If you pick this up again" until she has practiced on three days. This doesn't change the number.

The forecast is too high in three cases: a pattern whose gap has not come back yet (weekends only, for about three weeks), the start of a long break that the app cannot see coming, and weekends that are also practice exam days. It can be up to about 30% too low while she works on topics that are hard for her, because it expects as many misses later. The text then adds that the number may rise.

**Does it fit?** Not all of it. `FactLoadTests` plays a made-up student through 77 days with the 934 core cards, 7 practice exams and 85% right:

| Student | Core cards met | Of these, structures (of 148) | Average on days she studies | Longest day | Most due on one day |
|---|---|---|---|---|---|
| Every day | 473 | 141 | 27 min | 32 min | 65 |
| 7 days missed | 436 | 133 | 27 min | 32 min | 66 |
| Days missed before exams | 425 | 131 | 28 min | 32 min | 66 |
| Stops at 30 min | 472 | 141 | 27 min | 30 min | 63 |
| Stops at 15 min | 247 | 68 | 14 min | 16 min | 41 |

These are averages of six runs, with the longest day and the most due of any run. Each run picks every card as the review does, one answer at a time. The tests play one run each, and luck moves that by about 15 cards either way.

Structures take a third of the new cards, so fewer facts are met than when facts had the 30 minutes to themselves: about 330 instead of 473 with daily study.

**What weak topics cost the others.** This student studies every day, missed five practice questions on every topic of some categories before starting, and gets 60% right on those cards. Averages of four runs:

| Weak in | Weak topics supply | Weak facts met | Other facts met | All core cards met |
|---|---|---|---|---|
| 1D | No extra turns | 26 of 65 | 39% | 439 |
| | **Every second** | 65 of 65 | 25% | 349 |
| | Every third | 65 of 65 | 26% | 351 |
| 1A, 5D, 7C and 9A | No extra turns | 33 of 118 | 28% | 311 |
| | Every second | 92 of 118 | 14% | 256 |
| | **Every third** | 66 of 118 | 20% | 277 |
| Six categories | No extra turns | 61 of 236 | 26% | 284 |
| | Every second | 93 of 236 | 17% | 255 |
| | **Every third** | 66 of 236 | 24% | 278 |

Bold is what the app does. Every second would take half of what the other topics get when four categories are weak, so from four on it is every third, which takes less than a third. With one weak category the choice hardly matters: all its cards are met either way. The loss is spread evenly over the exam sections. Hard cards come back more often, so putting them first means fewer cards in total.

## Amino acid deck and progress

Start the trainer with reviewed data for all 20 standard amino acids. Include names, one- and three-letter codes, side-chain classes, reference drawings and charge under stated conditions. Review content before distribution. Do not generate answer keys at runtime for this deck.

Progress shows coverage of mapped topics with an explicit denominator, independent first-attempt accuracy, delayed recall, assisted attempts and unfamiliar application separately. Display sample counts, time range and unknown states. Keep CARS passage skills separate. Scores from her course's practice exams are [entered by hand](#practice-exam-scores) and kept apart from all of these. No scaled-score inference from generated quizzes.

Example milestone — recall all 20 one-letter codes in both directions independently across two different days. Show remaining items and allow editing. A missed reverse card leaves the forward card intact.

## Goals before a practice exam

Goals are suggested once, when an exam is the next one and at most 14 days away. The app takes the first three of these that apply (`GoalChoice`):

1. **Missed session questions that are due**, up to 10.
2. **One topic to work on**, 3 new questions right, or fewer if it has fewer left. It is the first topic on [Progress's list](#what-to-work-on) that still has a new question. Topics logged as gaps from the latest exam come first, until they are [made up for](#exam-mistakes). A topic with only missed questions left is covered by goal 1.
3. **Core fact and functional group cards that are due** and have a typed answer, up to 10. Amino acids have their own goals below. Only cards the daily 30 minutes are expected to reach by the exam are chosen.
4. **A lesson that was started** but not finished.
5. **Amino acid cards** missed last time or due now, up to 10, from the exercise with more of them.
6. **Five more amino acid structures**, or codes once all structures are recalled.
7. **Questions missed in a finished lesson** and not yet answered correctly without help.
8. **A lesson not started yet**, if none is in progress.

No goals are made on a practice exam day or the day after. They are made on the next day the app is opened, so questions logged on the day after can shape them. An exam at most two days after another therefore gets none, and says so. On those two days, a goal with new work (a topic, or a lesson or amino acid cards with something never tried) has no button and says why. Reviews and retries can still be opened.

**What counts.** Only answers given after the goal was made, up to the end of the exam day. An answer that was right when given keeps counting, even if its question or card is later missed, hidden, skipped or withdrawn. A finished goal is saved as finished and stays that way, also when the exam is moved or a question is brought back. The exception is a goal finished with fewer than it first asked for (see "Out of reach").

| Goal | Counts |
|---|---|
| Missed questions, topic | A right answer without a hint. For a topic, any question on it that was not used before the goal was made, including ones added later. A review of missed questions therefore never completes a topic goal too. |
| Due cards | The card typed right on its first try of the day, by the same rule as [topic labels](#which-answers-count). Not a shown answer, a rating or "I was right". |
| Amino acid cards | A right answer without help |
| Finishing a lesson | A right answer, even with a hint, because it is about finishing |

**Out of reach.** The text, the number and the list of cards or questions are saved with the goal and never change. Something not yet answered right can stop being able to count:

- It was hidden, skipped or withdrawn.
- A question no longer needs an answer, because its key was corrected or the iPad's clock was behind when it was answered.
- A card isn't due again until after the exam, because of "I was right" or a right answer too soon after the last one. A miss is different: it never makes a goal easier, so the goal stays open and says that the card comes back after the exam.

If too few are left, the goal is done when the rest are right, and it says why. Until the exam day is over, such a goal opens again if something can count after all, as after Undo. If none is left, it says that and leaves the count of goals. Once the exam day is over, nothing lowers what a goal needs.

**The button** only shows when an answer now can count. Otherwise the goal says what it is waiting for: tomorrow, a later day, later today, or room in today's reviews. If the saved answers can't be read, it says so instead of showing 0.

If an earlier exam is added, the later exam's goals are set again when its turn comes, unless one was dismissed or has progress. Past exams list only the goals that were done. Goals from an older version stay as they are, so the new kinds first appear for the next exam without goals. An older app version that adds an earlier exam drops the later exam's new kinds of goals, because it cannot count them.

## Stronger and weaker topics

Progress labels each of the 140 broad topics: the syllabus's 139 and Functional groups. `TopicStrengths` in DendriteCore works the labels out from the saved records every time. Only dismissed rewatch suggestions are stored, as a setting. A model never sets one. Narrower topics count towards their broad topic.

### Which answers count

An answer counts if it was given without help, the first time that question or card came up that day. That covers study session questions, [science passage](tasks/009-passages.md) questions, [timed section](tasks/010-timed-sections.md) questions once the section has ended, lesson questions, typed fact cards, and typed amino acid and functional group cards. In a [guided lesson](../curriculum/lessons_guide.md), only the transfer questions at the end count. Each step asks about what it has just taught, so its answers are saved and make the topic covered, but they never change its label, add a miss or make up for an exam mistake. They are stored with the skill `guided_step`, which is how `TopicStrengths` leaves them out. For a card:

- "Show answer" counts as not right, because the answer wasn't recalled.
- At least 6 hours must have passed since it last came up, so a retry just after midnight doesn't replace a miss. This is only for cards: a question answered right never comes back, so its answer has to count.

These don't count:

- an answer after a hint, or after the answer was shown
- a skip, or a rating the student gave, including "I was right"
- fact cards that aren't in the reviews: skipped with "I know this already", or removed
- an answer on the day she [went over that question or card](#working-on-a-gap) with the right answer in view, if it came after. A card's answer still on screen after midnight was seen on the new day too, so that card waits until the day after. Opening a question in a timed section's review, a passage's explanations or results on a later day, or the report of a study session or check-up again on a later day, is going over it too
- anything hidden with "Looks wrong", and questions or cards that no longer ship

An answer is marked by the question's current key. A question with corrected wording keeps its answers; one that asks something else has a new ID and starts empty.

### Working out a label by hand

1. Take the latest answer that counts for each question and each card in the topic. A question answered twice counts once.
2. Keep the 10 most recent questions and the 10 most recent cards.
3. Work out the share that is right, questions and cards together. With 5 or more questions, or with 3 or 4 that are all wrong, also work out the share for the questions alone, and use the lower of the two. Cards then can't hide missed questions.

| Label | Rule |
|---|---|
| Not enough yet | Fewer than 5 questions and cards |
| Needs work | Under 60% right |
| Strong | 80% or more, and right answers on at least two different days |
| Right so far | 80% or more on one day, with nothing left to check it on another |
| Getting there | Anything else |

For Strong, count the days of only the questions and cards kept in step 2 that are right now. All the days each one was right count.

**Nothing left** means every question in the topic is settled or hidden, and no typed card on it is in the reviews. A question answered right without help is settled. Right answers all on one day stay Right so far until new questions come, or until one of the topic's [two checks](tasks/003-question-bank.md#rules), a week later, is right too.

**Different days** means different calendar days, at least 6 hours apart, so studying past midnight is one day. Both days are read in the time zone of the later answer, so travel alone doesn't add one. An answer in a study session belongs to the day the session started, until it is on a later calendar day and at least 6 hours after the start. Then it has its own day.

Answers never expire, because a quiet month doesn't show that something was forgotten. They drop out only when 10 newer ones exist. After 30 days Progress shows the date of the last one.

### Exam mistakes

"Didn't know it" and "Reasoning slip" put a topic on the list of topics to work on. "Misread it" and "Ran out of time" don't, because they could happen on any topic. A mistake is never an answer and never changes a label. It stops counting after any one of these:

- a lesson logged on the topic on a later day than the exam
- right answers on two different days after the exam
- 5 different questions or cards answered since the exam, at least 80% of them right. Check this after each answer, using the latest answer to each.

A later miss, a new question, or a card leaving the reviews doesn't bring it back. An exam has no time, so for answers its day lasts until 6 the next morning.

If there is nothing to practice on the topic, Progress says how to clear the mistake and offers "I rewatched it" from the day after the exam.

### What to work on

A topic is in [the notebook](#what-the-tutor-remembers) if it is Needs work, has an open exam mistake, or has a video to rewatch. Dismissing the video leaves it there while it has something to practice. Needs work comes first, then more exams with a mistake, more mistakes, the lower share from step 3, and syllabus order. Progress has the full list of topics in the card below the notebook.

### Rewatching a video

Progress suggests rewatching the course's video when all of these hold:

- At least two different questions or cards are missed, on at least two different days. A question or card stops counting as missed once it is answered right. An open exam mistake counts on the exam's day, however many evenings it took to log.
- Those days are after the last lesson logged on the topic.
- The share from step 3 is under 60%, or there are no answers yet.
- If the student dismissed the suggestion, there is a new miss on a later day than that. That day also lasts until 6 the next morning. A dismissal dated after today is ignored.

Dismissing hides only the suggestion. The topic stays listed while it has something to practice.

So one bad session never triggers it, and it goes away once the student logs a rewatch or answers well again. A logged lesson matches a topic by its name in the list, by its short name ("Enzymes" for "How enzymes work"), or by a narrower topic's. A title that matches neither changes nothing, so the "I rewatched it" button is the sure way. The app has no links to videos, so it names only the topic and the last lesson logged.

### Kept apart

- **Coverage** is any topic with a logged lesson or any practice, right or wrong.
- **Performance** is the label.
- **Confidence** is the student's own latest ratings of cards and drawings, shown under each topic in the full list.

## Your week

A plan for the next 7 days, with today's part on Today and the rest on its own page. `WeekPlanner` in DendriteCore chooses it with the rules below. No model is involved and nothing is sent. It is stored as the setting `week.plan`. A saved plan that can't be read, or that holds impossible numbers or days, is set aside and a new one is made.

**What can be in it.** A guided lesson, [work on a gap](#working-on-a-gap), a 5-minute study session, recall of 5 to 10 cards on one topic, or a [short check-up](#short-check-up). Each has one line that says why, from her records, such as "You missed 3 of your last 5 questions on this."

**Why now.** The plan stays the same all day, but the line that says why is worked out when it is shown, from the labels on Progress. So are its numbers, and whether an item still counts toward a goal. Once nothing asks for an item any more, it moves to "If you have time" and says so: "You've improved on this today. It's still here if you want more practice."

**Time.** The daily review comes first, and its rules and limit don't change. Its expected time, a minute for each question due again, 3 minutes for each passage that has to be read again for those, and the items must fit in the same 30 minutes. If the questions due again don't fit beside the review, they are listed under "If you have time", and nothing that takes time is planned that day. Work on a gap counts as 15 minutes. When it doesn't fit today and nothing else that takes time does, it is under "If you have time" too. Future days are estimates, and count new cards and when those come back. A day has at most two items, one lesson, one piece of work on a gap and one item per topic. Nothing comes twice in a week. Recall of cards that the day's review already holds adds no time, and is done through either one. On a day when the review fills the time, that is all that fits. A later day with nothing extra is one short line.

**Order.**

1. Open [goals](#goals-before-a-practice-exam) for the next practice exam that are about a topic or amino acids. A topic on the list for another reason too appears once, with both. "Counts toward your goal" is shown only on an activity with questions or cards that the goal still needs, and recall asks those first. Goals about missed questions or due cards are noted in the same way on the rows for those.
2. A check-up, if one is due.
3. Topics to work on: first those with a gap to work on, by the lowest share right, then the rest in the order of [What to work on](#what-to-work-on).
4. Topics of lessons logged in the last 14 days that are still "Not enough yet".
5. Topics from the weakest areas of her [score reports](#what-a-report-changes) that are "Not enough yet", in the places that are left.

Everything from 1 to 4 is placed for the whole week before anything from 5. Topics she worked on in the last 7 days wait behind the others. Each topic starts with its guided lesson if she hasn't finished it, then work on its gap, then a study session, then recall. The first that fits is taken. A "Reasoning slip" on an exam, a lesson just logged, or a score report skips the guided lesson. The same topic comes up again after two days at the earliest, or one if the activity counts toward a goal. Swaps keep that distance too.

**Exams.** Nothing is planned on a practice exam day, the day after, on MCAT day or later. Cards and questions due on those days are expected on the next day that isn't one of them, and take up its time. In the 14 days before the MCAT there are no lessons she hasn't started, no cards she hasn't met and no suggested check-up. An MCAT date that is unset or has passed is ignored.

**Work in progress.** An open session on a gap comes first today, with the time it still needs, and no other is planned beside it that day. If today's plan didn't give it time, it takes 15 minutes from the rest: questions due again and items that no longer fit beside it move to "If you have time", and there are still at most two items. On a day with no plan it is under "If you have time" itself. While a study session is open, the questions due again can't be started, so the week says that it is open and doesn't call the daily review enough.

**Passages and timed sections.** The week never suggests one: she finds them under Study session. What she answered in them counts like any other practice, for labels, for when she last worked on a topic and for what is done. A timed section counts once it has ended. Missed passage questions are in the questions due again, and open with their passage. Planned items and the check-up leave them out.

**While a timed section is open** no plan is made, and nothing starts from Today or the week's page, which both lead back to the section. Its questions are held, so a plan made then would leave them out all day.

**Held back.** A question or card she [went over today](#working-on-a-gap) isn't counted as due or planned until tomorrow.

**Skip and swap.** What she skips or swaps stays away for 14 days, 7 for a check-up, or until tomorrow for work on a gap. Either can be undone until the page is opened again. A swap takes something that isn't planned, or else something from a later day, and prefers another topic.

**Passages.** A study session opened from the week asks nothing about a passage, because its 5 minutes have no time to read one. That lasts until the session ends, also after a relaunch. Missed passage questions come back with the questions due again, which count the reading time.

**After a review.** The report of a review across topics offers the first thing in today's plan that isn't done, if there is one. What is under "If you have time" isn't offered there.

**Done.** There is no tick. Only answers from that day count, and a later day never shows as done. Answers to hidden questions and cards don't count. An item whose lesson, questions or cards are gone is left out.

| Item | Done when |
|---|---|
| Lesson | Its last question is answered |
| Study session | 3 different questions on the topic are answered, or all that are left if fewer |
| Work on a gap | The session on that topic is finished |
| Recall | That many different cards on the topic are answered, in the daily review too |
| Check-up | It is finished with at least one answer, or every question is answered |

**When it changes.** It is made once a day, from what was recorded before that day, so an answer never moves what is planned. Only the count of questions due again on the later days follows today's answers, so that it agrees with Coming up on Progress. Questions that no longer fit beside what is planned then say "if you have time". Work on a gap that she started or finished today leaves the later days, and so does a lesson or a check-up that she finished today. It is made again only when a practice exam or the MCAT date changes. Each day starts fresh, so a missed day leaves nothing behind.

### Short check-up

One question on each of up to 10 topics that are "Not enough yet", to find weak spots without covering everything. The exam sections take turns, and so do the categories in each. Topics closest to a label go first. When a category in a weak area of a [score report](#what-a-report-changes) is among those whose turn it is, its topics go before the others, until they have half of the questions. Then all others come first. No topic is left out for that while there is room, so with 10 topics or fewer all are asked. A question she has never used goes before one that is due again. Questions of passages and of timed sections, open or ended, are left out. A section takes none of the check-up's questions either, because they are saved as shown when it starts. Your week suggests one only when at least 5 topics qualify and none was taken in the last 7 days. She can start one from the page at any time, and stop and come back. Its report and the week's page show the day it was finished.

Its answers count like any others, so one answer never labels a topic. The results use the label each topic has afterwards:

| Result | Label |
|---|---|
| Need work | Needs work |
| Getting there | Getting there |
| Look fine | Strong, Right so far, or Getting there with at least 80% right |
| Not enough yet | Not enough yet, with how many more answers it takes |

## Practice exam scores

From the exam's own day, the student can [import her course's score report](#importing-a-score-report) or type in the four section scores, each from 118 to 132. Any of them can stay empty. The app adds up the total (472 to 528) only when all four are there. She can also enter how many questions she got right, out of how many, in biology, biochemistry, general chemistry, organic chemistry, physics, psychology and sociology.

**Recorded and shown only.** The scores and numbers on this page change no topic label, card, goal, suggestion or part of Your week. Only an imported report's [foundational concepts](#what-a-report-changes) say where to look. The app makes no prediction from them and gives no target, percentile, readiness claim, praise or alarm. They are never sent to ChatGPT, and the files she can share leave them out. The app never asks for the course's questions.

**Progress** shows each section's latest score, a small chart of its scores on one scale for all four, and how far it moved since the last exam that has that section. It names the lowest section of the latest exam with at least two section scores. Sections that tie are all named, and if all are equal it says so. For a science section it links to the [topics to work on](#what-to-work-on) there, and to a timed section if enough unused questions are left. For CARS it says that the course covers it.

**Today** offers it in one line below the suggestion, from 17:00 on the exam's day until she saves scores, closes the line or two weeks pass. Only the latest exam taken counts, and an exam moved to another day asks again. `ExamScorePrompt` is the rule. Once she has typed something that isn't saved, the line and the button on Progress say "Finish your scores from" that exam.

**With its exam.** Scores follow an exam that is renamed or moved. Deleting an exam with scores asks first, then deletes both together. If the exam plan can't be read and she starts a new one, the scores stay, and Progress shows them as not in her exam plan. Scores that can't be read, or come from a newer version, are left as they are until she chooses to start over. What is typed is kept until she saves or discards it. Deleting its exam, or starting a new plan, takes an unfinished entry along, and the question before it says so.

## Importing a score report

Progress → **Import a report** first says to open the arrows beside the subjects before saving the PDF, then opens Files. Topics listed below a subject are left out, also one called like a subject, because they stand further in. She picks the PDF that her course prints, and a page shows what was read, each number in a field. Nothing is saved before **Save**. The PDF is read on the iPad with PDFKit. It is never sent, copied or kept. No model is involved.

**What is read.** The exam's name and the day it was taken, not the day it was printed; the total and section scores; right answers by section, subject, foundational concept, skill and difficulty; and changed and flagged answers. Numbers are matched to labels by their place on the page, because the text of these files is in a scrambled order and cut off at the right edge. Charts of time are skipped. Results by what the passage is needed for are drawn as pictures, so only their number of questions can be read. She can type in the rest.

| Rule | Why |
|---|---|
| A section score that isn't in the file is worked out from the total and the other three, and the page says so | It is the only number ever filled in |
| The number right comes from the share and the number of questions, only if exactly one number gives that share | Rows show a percentage |
| In a bar, only a share on green counts as right. A bar with other colors only has nothing right. Without clear colors the number stays empty | One number in a bar could be right, left open or wrong |
| A row that is there twice with different numbers stays empty | Nobody can tell which one is right |
| Anything else that isn't found stays empty and marked | A guess would look like a result |
| Foundational concepts, science skills, CARS skills and difficulty are added up and compared with the sections, passages with their section, and sections with the total. What doesn't agree is marked until it does | Finds misread and cut off numbers |
| Subjects aren't added up, and psychology and sociology in one row stay one row | A question can count for two subjects |

**Save** asks once if numbers contradict each other, and names them: "Check again" or "Save anyway". It also asks before the report replaces different scores that she typed for that exam and hadn't saved. What she typed and the report doesn't have stays as her unfinished entry.

A locked file, a scan, another kind of PDF or a file over 50 MB or 60 pages is refused with the reason, and she can type the numbers in on the same page. A report is known by its title and at least three section scores, sections, foundational concepts or skills.

**Which exam.** If an exam already taken has the same day, or clearly the same name ("FL 1" and "Full Length 1"), she is asked whether it is that one. Otherwise the report is saved with its own name and day, and isn't added to her exam plan. The same report imported again replaces the first one, also after its exam was renamed. Scores she entered by hand are replaced only where the report has a number.

**With its exam.** A report follows an exam that is renamed or moved. Deleting the exam, or its scores, asks first, says that the report goes too, and deletes all of it together. A report can also be deleted alone; its scores then stay. If she changes a section score by hand, the report's page shows the new sum with the total that was on the report, and no longer says that a score was worked out.

**Progress** lists each report with its own date, the newest first, with right answers by foundational concept. It shows what an area was on the report before only if both have at least 10 questions in it. Like scores, reports come without a prediction, percentile, target, praise or alarm, are never sent to ChatGPT, are left out of the files she can share, and are in backups.

### What a report changes

`ReportAreas` in DendriteCore ranks the 10 foundational concepts, each with the syllabus categories under it: 5 is 5A to 5E. Plain rules, no model. One concept covers many topics, so a report says where to look and never what she doesn't know. It sets or changes no topic label, card, review date or goal.

| Rule | Value |
|---|---|
| Weight by the exam's age | In full for 21 days, then evenly down to half at 56 days and nothing at 112 |
| More than one report | Each counts half as much for an area as the next newer one that has it. With an exam every week or two, age alone would let the old ones outweigh the newest |
| Few questions | Each area counts as having 10 more questions, answered at her average over all areas. So 1 of 4 right ranks behind 9 of 30 |
| How many | The 3 weakest, and only those below her average |

**Your week** offers topics in those areas that are "Not enough yet" and not on its list for another reason. The areas take turns, and so do the categories in each; topics closest to a label go first. They start with questions, not a lesson. They only take places that her own answers, mistakes, lessons and goals leave, and never more than those and the check-up have, so at most half of the week is from reports. A swap keeps to that too. The line that says why has the numbers and the exam: "You got 9 of 30 right on Trial 2 in “Proteins, genes and metabolism”, which this is part of." It names the exam that lowered the area most.

**When.** A report counts in the plan from the day after its import, so nothing planned for today moves. Importing the same report again with corrected numbers counts at once: the reasons in today's plan follow, and what the report no longer points at moves to "If you have time". The check-up uses it at once, because its questions are chosen when it starts. Once a topic has a label, only her own answers decide about it. Deleting a report ends its effect at once: what it put in today's plan moves to "If you have time".

## Mistakes on a practice exam

From the exam's own day, the student can log each question they missed: the exam section, a syllabus topic, one of four reasons (didn't know it, misread it, reasoning slip, ran out of time) and an optional note in their own words. CARS has no topics. The app never asks for the question, because it is copyrighted. From Today the form opens directly while nothing is logged for that exam, and its list after that.

The log is the student's own report. It is not an answer or evidence of recall, so it changes no card, goal or session. It can put a topic on [the list to work on](#exam-mistakes).

`MistakeLog.loggedTopics` in DendriteCore lists each miss that has a topic, for topic strengths. Anything that uses it must follow these rules:

- **Count exams, not logging days.** One exam can be logged over several evenings. `examDay` is the same for the whole exam and never later than its first logged mistake, even if the exam was then moved.
- **Weigh the reason.** "Didn't know it" and "Reasoning slip" suggest a topic gap (`suggestsTopicGap`). "Misread it" and "Ran out of time" do not.
- **Expect mixed topic levels.** A topic can be a broad one, a subtopic or one the syllabus no longer lists.
- **These are misses, not a success rate.** The app does not know how many questions were right.

Each log keeps its own copy of the exam's name and day. If the exam is deleted, the log stays listed under Practice exams until the student deletes it. That leaves records this version cannot read. Nothing can be deleted while the log or the exam plan cannot be read.

A note holds up to 1,000 characters. A longer one can't be saved, and is never cut. What is typed is kept as it is typed, for a new question on each exam and for a change to each logged one, until it is saved or discarded. It goes with its exam or entry, so starting a new plan clears the new questions along with the old exams.
