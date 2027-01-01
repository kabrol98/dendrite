# 003: Question bank and study sessions

Multiple-choice questions stored on the iPad and practiced in sessions on one topic, or in one review of every question that is due again. Everything is local and offline. If the shipped bank is empty, the app shows no way in. The file format is in [curriculum/questions.md](../../curriculum/questions.md).

## Rules

| Subject | Rule |
|---|---|
| Used | A question is used once it is answered or its hint is opened. Only seeing it leaves it unused. |
| Answers | Selecting an option does nothing until Check. The first checked answer counts and cannot be changed. |
| Missed | A wrong answer, or a hint. It comes back on a later calendar day, not after a number of hours. |
| Settled | Right without a hint. It does not come back, except for the checks below. |
| Checks | In each topic, the first 2 questions answered right the first time come back once, after 7 days. Right again settles them; anything else is a miss. This shows whether a topic holds up on a second day. Every new question she gets right while [working on a gap](../learning.md#working-on-a-gap) gets this check too. |
| Gone over | A question she went over while working on a gap, or whose answer she looked up in a passage or a timed section, waits until the next day. An explanation or a report left on screen overnight was seen on the new day too. Days are counted in the time zone she is in now, so travel alone never makes one. If a session is already asking it, a right answer that day shows in the report as given after seeing it, and it still comes back. |
| New or review | An answer is new only if the question was never used before. The report counts the two separately. |
| Order | Up to 2 of every 5 questions are reviews: misses first, then checks, the oldest of each first. The rest are new. A question appears once per session. |
| Review all | Asks every due question, whatever its topic, in the same order. It has no time limit and nothing new. Each answer counts for its question's own topic. |
| No new questions left | The session says so, and offers review if any is due. |
| Left open overnight | A session never repeats a question. If nothing is left but one it asked on an earlier day is due again, it ends with its report, so a new review can ask it. |
| Time | Counts only while the session is on screen with no sheet over it, by a clock that changes to the iPad's date do not affect. After it runs out, the question on screen can still be finished. |
| Looks wrong | Hides the question everywhere and leaves it out of every result until it is brought back. Undo in the notice returns to it. |
| Ask the tutor | Offered beside an answered question and in the report, never before an answer. It opens over the session, which pauses. Nothing is sent until the student sends a message. The conversation is saved for that question in that session. Working on a gap has [its own rules](../tutor.md#working-on-a-gap). |
| Report seen later | It shows the answers. Opening it on a later day holds its questions back until the day after, like the [results of a passage](009-passages.md#rules). The report at the end of a session holds nothing back, since a review left overnight ends so that its misses can be asked again. |
| Next step | One of five, chosen from the answers in `SessionReport.nextStep`. |

An open session is saved at every step, including an opened hint, and continues after a relaunch on the question she was on. Whether an answer was right is worked out from the question's key each time, so correcting a key corrects old results.

Missed questions from a [science passage](009-passages.md) come back in these sessions too, beside their passage. So do those from a [timed section](010-timed-sections.md). While one is open, its questions are not asked here.

## Choosing a topic

Topics with due questions come first, then up to two suggestions with new questions left, then the rest by exam section. A topic is listed once. Suggestions are the topic a lesson or Progress led here for, then lessons logged in the last 14 days, then topics practiced in the last 14 days. Search also knows everyday names, such as "Krebs" ([`search_words.json`](../../curriculum/search_words.json)). The topic, length and Start stay in a bar below the list, which hides while she types.

## Storage

Migration `v4-question-bank` adds four tables and changes no others: `bank_questions`, `bank_flags`, `bank_sessions` and `bank_uses`. All are in backups. A backup from before them restores with an empty bank, then gets the shipped questions.

A row this version cannot read is left out of sessions but stays in the file, and is replaced if the app ships that question. An answer like that is never asked again in its own session, which would overwrite it, and a question marked as looking wrong stays hidden even if the time of the mark cannot be read. Back up and restore says how many rows this iPad has. Such a row never stops the app, a backup or a restore. Before a restore the student sees how many such rows the backup has. Other damage to a backup is still refused.

A review across topics is an ordinary row in `bank_sessions`, with `review.all` in place of a topic ID (`PracticeSession.allTopics`). It needs no migration. The version just before this one keeps the answers and offers any question left unanswered, but adds no more.

A [short check-up](../learning.md#short-check-up) is one too, with `review.checkup` (`PracticeSession.checkUp`). All its questions are saved unanswered when it starts, together with it or not at all (`startSession`), so closing the app keeps them. An older version still offers those questions, then says none are left.

`topic_id` is a syllabus ID with no link to `topics`, which holds the topics the student edits. For the same reason session answers are not in `study_events`, so the tutor’s notes do not include them yet. [Prep goals](../learning.md#goals-before-a-practice-exam) read them from the bank. The tutor gets one answer when the student asks about that question, and the missed ones on one topic when she shares them to work on a gap. Progress reads them all for [topic labels](../learning.md#stronger-and-weaker-topics).

`bank_questions.origin` is `starter` or `generated`. [Question top-ups](007-question-top-ups.md) write `generated`. Updating the shipped files never touches those rows.

## Try it

Launch a Debug build with `-demo`. It has 13 made-up sums in three topics. The next normal launch withdraws them. Add `-full-bank` for 695 sums, five for each broad topic.
