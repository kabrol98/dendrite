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

For factual recall, use stable cards per concept, direction and skill. For the first prototype, bring every reviewed card back: 1 day after a first independent success, then 3, 7, 14 and every 30 days, each counted from the day a due card was answered independently and correctly. An early success changes nothing. Retry misses after 3 other cards, ahead of other due reviews, and check them the next day; the spacing then restarts. For later scheduling evaluate FSRS using persisted review timestamps and ratings. Keep pending items across restarts. Avoid treating exposure, a reveal or a skipped question as success.

## Self-rated drawings

The student draws a side chain, compares it with the reference, then marks it. The saved ratings set the schedule, using the typed cards' intervals:

| Rating | Comes back |
|---|---|
| Got it, when due | After 1, 3, 7, 14, then every 30 days |
| Got it, early | No change |
| Partly | The next day; intervals start over |
| Missed it | After 3 other drawings, then the next day; intervals start over |

Due and missed drawings come first, then ones never drawn. When nothing is due, the student can practice all 20. Typed cards and drawings have separate queues, so neither counts towards the other's "3 others". Progress shows the latest rating of each drawing and labels it as the student's own.

Any other self-rated card must use the same rule: `SelfGrade.outcome` in DendriteCore, with `ReviewQueue(reviews:)`. [Fact cards](tasks/004-fact-cards.md) do.

## Amino acid deck and progress

Start the trainer with reviewed data for all 20 standard amino acids. Include names, one- and three-letter codes, side-chain classes, reference drawings and charge under stated conditions. Review content before distribution. Do not generate answer keys at runtime for this deck.

Progress shows coverage of mapped topics with an explicit denominator, independent first-attempt accuracy, delayed recall, assisted attempts and unfamiliar application separately. Display sample counts, time range and unknown states. Keep CARS passage skills separate. Store dated external exam scores with source and section. No scaled-score inference from generated quizzes.

Example milestone — recall all 20 one-letter codes in both directions independently across two different days. Show remaining items and allow editing. A missed reverse card leaves the forward card intact.

## Goals before a practice exam

Goals are suggested once, when an exam is the next one and at most 14 days away. The app takes the first three that apply:

1. Amino acid cards missed last time or due now, up to 10, from the exercise with more of them.
2. Questions missed in a finished lesson and not yet answered correctly without help.
3. A lesson that was started but not finished.
4. Five more amino acid structures, or codes once all structures are recalled.
5. A lesson not started yet, if none is in progress.

The text and the list of cards or questions are saved with the goal, so it stays the same until the exam. It completes when enough different items have been answered correctly since it was set, up to the end of the exam day. Shown answers never count, and hints count only for finishing a lesson. A later miss does not undo a goal. Logged lessons are exposure, so they neither suggest nor complete one.

If an earlier exam is added, the later exam's goals are set again when its turn comes, unless one was dismissed or has progress. Past exams list only the goals that were done.

## Mistakes on a practice exam

From the exam's own day, the student can log each question they missed: the exam section, a syllabus topic, one of four reasons (didn't know it, misread it, reasoning slip, ran out of time) and an optional note in their own words. CARS has no topics. The app never asks for the question, because it is copyrighted.

The log is the student's own report. It is not an answer or evidence of recall, so it changes no card, goal or session yet.

`MistakeLog.loggedTopics` in DendriteCore lists each miss that has a topic, for topic strengths. Anything that uses it must follow these rules:

- **Count exams, not logging days.** One exam can be logged over several evenings. `examDay` is the same for the whole exam and never later than its first logged mistake, even if the exam was then moved.
- **Weigh the reason.** "Didn't know it" and "Reasoning slip" suggest a topic gap (`suggestsTopicGap`). "Misread it" and "Ran out of time" do not.
- **Expect mixed topic levels.** A topic can be a broad one, a subtopic or one the syllabus no longer lists.
- **These are misses, not a success rate.** The app does not know how many questions were right.

Each log keeps its own copy of the exam's name and day. If the exam is deleted, the log stays listed under Practice exams until the student deletes it. That leaves records this version cannot read. Nothing can be deleted while the log or the exam plan cannot be read.

A note holds up to 1,000 characters. A longer one can't be saved, and is never cut. What is typed is kept as it is typed, for a new question on each exam and for a change to each logged one, until it is saved or discarded. It goes with its exam or entry, so starting a new plan clears the new questions along with the old exams.
