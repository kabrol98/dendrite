# Starter question review sheet

Status: **every check is done**, but no person has reviewed the questions. There are 2,076, about 15 for each of the 140 broad topics. Data: [`questions/`](questions). Format and rules: [questions.md](questions.md).

A model wrote these questions and other model passes checked them. That reduces mistakes. It does not guarantee accuracy.

## The first 695 questions

39 of these have since been [replaced](#replaced-for-being-too-close-to-published-exercises).

A blind check means that a separate agent answered every question without the key, then judged the key, hint, explanation and sources.

| Categories | Questions | Blind check | Second model |
|---|---|---|---|
| Released: parts of 1B, 1D, 2C, 3A, 4C, 5D, 5E, 6B | 80 | 80 of 80 keys agreed | 80 of 80 agreed, 13 questions corrected |
| 1A to 2C, the rest | 170 | 170 of 170 agreed, 17 corrected, 1 dropped and replaced | 170 of 170 agreed, 17 corrected |
| 3A, 3B, 6A to 6C, the rest | 135 | 135 of 135 agreed, 22 corrected | 135 of 135 agreed, 19 corrected |
| 4A to 5E, the rest | 165 | 165 of 165 agreed, 11 corrected | 165 of 165 agreed, 12 corrected |
| 7A to 10A | 145 | 145 of 145 agreed, 39 corrected | 145 of 145 agreed, 12 corrected |
| **Total** | **695** | 5 for each of the 139 broad topics | |

One question, `5e.q.which_way_from_here`, was corrected once for both checks.

The blind checks were done by Claude agents. The second model is Astra, run in Codex.

Rewritten questions were then checked again:

| Recheck | Questions | Result |
|---|---|---|
| Blind check of questions with a changed prompt or options, or new since their first check | 73 | 73 of 73 keys agreed, 4 corrected |
| Second model, on questions rewritten after it first read them | 46 | 46 of 46 agreed, 4 corrected |
| Blind check of the 13 questions whose prompt or options changed in the last round | 13 | 13 of 13 keys agreed, none corrected |
| Reading of the questions whose hint or explanation changed in the last round | 31 | None corrected |

## The second 678 questions

692 were written and 14 dropped along the way.

| Categories | Written | Blind check | Second model | Kept |
|---|---|---|---|---|
| 1A to 1D | 135 | 134 of 135 keys agreed | 135 of 135 agreed | 130 |
| 2A to 3B | 150 | 150 of 150 agreed | 150 of 150 agreed | 143 |
| 4A to 5A | 120 | 120 of 120 agreed | 120 of 120 agreed | 120 |
| 5B to 6C | 143 | 143 of 143 agreed | 143 of 143 agreed | 143 |
| 7A to 10A | 144 | 144 of 144 agreed | 144 of 144 agreed | 142 |

In the one disagreement, the checker found that its own answer was a slip.

Every question whose prompt or options changed, or that was new, was then answered again without the key by both. In four rounds of 73, 41, 39 and 13 questions, all keys agreed.

## Replaced for being too close to published exercises

The library the writers used leaves out the textbooks' exercises, so nobody noticed at first that some questions were close to one. All questions have now been compared with the public exercises. 39 of the first 695 were too close, and new questions on the same topics took their place. Both checks agreed with all 39 keys. Two of the new questions were then dropped: `3b.q.vessels_kept_out` was close to another exercise, and studies disagree about `3b.q.one_testis_left`.

Eight of the 39 had been released, and are withdrawn: `1b.q.lost_exonuclease`, `1d.q.complex_four_blocked`, `1d.q.count_aldoheptoses`, `3a.q.same_messenger_two_tissues`, `4c.q.internal_resistance`, `4c.q.membrane_field`, `5d.q.no_self_aldol` and `5e.q.freezing_and_entropy`.

After those checks, the prompts of four questions were made clearer. Both models answered them again: all 4 keys agreed.

## Changed beyond the checkers' wording

- **Replaced:** `1c.q.mixed_virus` was too close to a published test item. `1c.q.two_altered_coats` takes its place.
- **Replaced:** `2a.q.antibiotic_side_effect` and `1b.q.antibiotic_side_effect` gave each other away. Neither was released. `2a.q.lost_mitochondria` takes the place of the first.
- **Key moved:** `2c.q.silent_growth_factors` now asks about adding the signal instead of blocking it, so its key went from d to a. It is the only key that changed.
- **Released questions:** no key or letter changed. Five have a reworded prompt or option, with the reasons in [question_changes.json](question_changes.json).

## Limits

- Most sources are OpenStax sections. A check shows that each supporting quote is in the cited section, not that it was read correctly.
- The comparison with exercises was one careful pass over text. It could have missed some, most likely those that depend on a drawing.
- Second sources were mostly read as search summaries, not as full papers.
