# 010: Timed sections

One science section at the exam's pace. Opens from **Timed section** in Study session. Everything is on the iPad, and a section itself sends nothing to ChatGPT. It uses the [science passages](009-passages.md) and the questions that ship with the app.

| Length | Passages | Single questions | Questions | Time |
|---|---|---|---|---|
| Full section | 10 | about 15 | 59 | 95 min |
| Half-length | 5 | about 8 | 30 | 48 min |

Passages have 4 to 6 questions, so the number of single questions makes up the exact total: 11 to 16 in a full section and 6 to 9 in half of one.

## Rules

| Subject | Rule |
|---|---|
| Sections | Bio/Biochem, Chem/Phys or Psych/Soc. Single questions are on topics of the section's own categories, one for each topic as far as possible. |
| Only new | Takes passages never opened, and questions never shown in any session. None that is hidden, written by ChatGPT, or waiting in an open tutor session. Starting uses them all up. |
| How many are left | Shown for each section. The 159 passages make 6 full sections each in chemistry and physics and in psychology, and 3 in biology. At half length they make 12, 12 and 7. Opening passages for practice lowers that. The number comes from the real lengths of the passages and the single questions left, and each section is picked so that the others can still be made. When a full one can't be made, the screen offers the half length or says there is none. |
| Until the end | No hints, answers, tutor or other screens. She can go back, change an answer, flag a question, and open a list of flagged and unanswered ones. |
| No pause | The clock goes on if she leaves or closes the app, as in the exam. The first screen says so. |
| Clock | Can be hidden. One warning when 5 minutes are left, even while hidden and over the list of questions. It shows the time left until she closes it. |
| Time runs out | The section ends with every answer kept. If the app was closed, it ends at the moment the time ran out, and the results open at the next launch. |
| What counts | Answers count towards topics once, when the section ends. Wrong ones return in study sessions like any other. A question without an answer counts as not right in the results, but not towards its topic. It doesn't return, and isn't offered as new in practice either, since she may have read it. |
| ChatGPT, while it is open | Nothing about her studies is sent, and the section's questions are held, so no request can contain one. No top-up, tutor session or check of a drawing starts, and the list of models isn't looked up. One under way stops before its next request: a top-up is tried again later, and a tutor session continues when she returns to it. The most that can still go out is the end of a step that had already started, such as renewing the sign-in, which holds no study data. |
| ChatGPT, once it has ended | Its single questions are ordinary questions. Their prompts can be in the list of questions a top-up must not repeat, and she can work on a miss with the tutor, once she has [agreed](../tutor.md#what-the-tutor-is-told-about-her) as always. Passage questions are never sent. |
| If it can't be read | The app asks the saved section itself whether one is open. While the iPad can't read that, or her saved passages or questions, nothing is sent, no page and no shortcut is open, and it tries again every second. She sees **Opening your saved answers**, and the app goes on by itself once it can. After three seconds the page says that nothing was deleted, that the app keeps trying, and what she can do: close and reopen it, or free some storage. There is no way past it, because an app without its answers could send a question of the section or end a saved session. It offers no restore either: a restore first has to clear what can't be read, so it fails as well. Nothing is deleted: the section keeps its answers and its clock, and returns by itself. A sheet that was already open stays, so what she typed isn't lost. A section whose own row is damaged, or from a newer version, can't be opened or ended. It keeps its questions: none comes up anywhere, and its answers count for nothing. It blocks nothing else. |
| Changed by an update | Questions that are no longer in the app are left out, also of an open section, so its count goes down. Nothing takes their place. The answers stay saved, and the results say how many were left out. Time spent on one, also while the app was closed, stays with it, so the times shown add up to less than the time used. |
| Results | Right out of the total, time for each passage, by passage or single question, by topic, then each question with its explanation. Past sections stay open to review. |
| Reviewing later | Opening a question shows its answer, so it follows the [rule of passages](009-passages.md#rules): it waits until the next day, and a right answer before then counts for nothing. One left open overnight was seen on the new day too. |
| Why she missed it | The reasons of the exam mistake log. Saved with the section, not in that log, so a miss never counts twice. |
| No score | The results say that these questions haven't been matched to the exam's scale, so a score would be a guess. |

## The clock

`SectionClock` is saved at every step with the time used so far. It counts with the iPad's time since it was switched on, which goes on during sleep and ignores changes to the date, time or time zone. That starts over when the iPad restarts, and means nothing on another iPad. Then the date fills the gap, and a date that was set back adds no time. From then on the clock runs by itself again. If the saved clock is missing or damaged, the time since the section started is used.

The time between two steps goes to the question on screen, so the times add up to the time used.

## Storage

Migration `v10-timed-sections` adds `passage_marks`: time on screen, flag and reason for each question. The section, its questions and its answers are in the tables of [passages](009-passages.md#storage), in the order asked. Its answer to a question always goes before later reviews of it, whatever their dates say. `saveTimed` saves an answer, its mark and the clock together or not at all. The clock, the question on screen and the place in each passage are the setting `timed.place`.

All of it is in backups. A backup made during a section goes on from there, with the time since then counted. An older backup restores without timed sections. **Erase all study data** clears them.
