# 009: Science passages

A passage and its questions, side by side. Opens from **Science passage** in Study session. Everything is on the iPad and nothing is sent to ChatGPT. If the app ships no passages, it shows no way in. The file format is in [curriculum/passages.md](../../curriculum/passages.md).

## Rules

| Subject | Rule |
|---|---|
| Choosing | Any passage, a section, or a topic in it. Unused passages come first. When all that fit are used, one is offered again and the screen says so. |
| Invented | The chooser and every passage say that the study and its numbers are invented for practice. |
| Layout | Side by side in landscape. Stacked in portrait and at the accessibility text sizes, where she can also show only the passage or only the question. Each part scrolls on its own and keeps its place while the other has the screen. |
| Answers | As in a [study session](003-question-bank.md#rules): the first checked answer counts, and **Looks wrong** hides a question, with Undo. |
| Topic labels | A first answer without help counts towards the question's own topic. |
| Missed | Follows the rule for missed practice questions. It returns in an ordinary study session or review, with its passage beside it. |
| Answer seen | Only the first answer of a day counts, since the explanation follows it. If she repeats a used-up passage that day, a slip is no miss, and a right answer doesn't make up for one: the results leave both out of the score, its total too, and say why. If none of her answers count, they show **No score this time**. Reading the explanations or the results on a later day, or still having them on screen then, counts as seeing the answers again: the questions wait until the next day, and a right answer before then settles nothing. |
| Used | Starting a passage uses up all the questions it has then, answered or not. |
| Changed by an update | An open passage goes on with the questions it started with that are still in the app. A question the update added is not asked in it. |
| New questions in a used passage | Offered once the unused passages that fit are used, before any repeat, and asked alone. A repeat for another topic leaves them out. A timed section never takes such a passage, because she has read it. |
| Withdrawn | A question the app no longer has is treated like any withdrawn question: never asked again, and left out of results, topic labels, Your week and shared answers. Her answer stays saved and in backups, and a right one still counts for a [goal](../learning.md#goals-before-a-practice-exam). The results say how many were left out. |
| Going back to 0.6.1 | Not supported. 0.6.1 can drop a later exam's suggested goal that was finished with fewer than it asked for, if its right answers were to replacement questions. Her answers and her own goals stay. |
| Tutor | Not offered on passage questions, and top-ups never send their prompts. [Work on a gap](../learning.md#working-on-a-gap) leaves them out. |

An open passage is saved at every step and shows on Today as **Continue your passage**. It returns to the same question and place in the passage, even after the app was closed. A missed question that returns in a study session starts its passage at the top after a relaunch.

## Charts and tables

`PassageExhibits` draws charts with Swift Charts: line, scatter and bar, with linear or log axes and error bars. Bars always have a linear axis. Color, symbols and dashes tell lines apart, and color and stripes tell grouped bars apart. VoiceOver reads the kind of chart and its axes, then every value of each series. At the accessibility text sizes, **Show the numbers** lists them on screen. Chart labels stop growing at the second accessibility size, so that they fit.

`PassageSplit` takes its width from a `GeometryReader`. Don't measure the panes and set their widths from the result: that once laid the screen out endlessly. `thePassageRestsWhenLeftAlone` guards against it.

## Storage

Migration `v9-passages` adds `passage_sessions`, `passage_uses` and `passage_flags`, and changes no other table. It works whichever of migrations 7, 8 and 10 are present. All three tables are in backups, and an older backup restores with them empty. **Erase all study data** clears them. The place in the open passage is the setting `passage.place`.

`BankSnapshot.including` adds the answered and hidden passage questions to the question bank, so returning questions, topic labels and hidden questions need no rules of their own. It puts them in the order they were answered, since a passage's questions are all saved when it starts. One more hint or answer is added with `BankSnapshot.add`, because reading everything again takes longer with every answer.

## For [timed sections](010-timed-sections.md)

- `PassageRecord.unused(_:section:)` lists the passages never opened or reserved. `updated(_:)` lists the used ones with new questions.
- `PassageSession.reserve(_:questionIDs:)` makes the rows for a session's passages and any single questions.
- `PassageStore.startPassages(_:reserving:)` saves them together or not at all. It throws if a `timed` session would reuse a question from an earlier passage session, or one answered or hinted in ordinary practice.
- Until a `timed` session has ended, its questions (`PassageRecord.heldQuestionIDs`) come up nowhere else.
- Answers in a `timed` session count once it has ended.

To look at every chart and table, run the test `gallery()` with `TEST_RUNNER_PASSAGE_GALLERY` set to a folder. It saves each as an image, at the normal and largest text sizes.
