# Starter question review sheet

Status: **one recheck still to come, for 13 questions**, and no human review. Data: [`questions/`](questions). Format and rules: [questions.md](questions.md).

A model wrote these questions and other model passes checked them. That reduces mistakes. It does not guarantee accuracy.

## Where each group stands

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

## Still to come

The last corrections changed the prompt or options of 13 questions. Whoever applied them did not certify them. The files say `source-checked` because the app loads nothing else, so don't release these until a blind recheck passes:

- `1b.q.two_blots_disagree`
- `1c.q.two_altered_coats`, `1c.q.fins_and_flippers`
- `2b.q.toxin_when_crowded`, `2b.q.drug_after_integration`
- `2c.q.silent_growth_factors`
- `3b.q.thin_plasma`, `3b.q.two_rhythms`, `3b.q.missing_class_two`
- `4a.q.ramp_or_straight_up`, `4a.q.two_water_slides`
- `6b.q.cup_and_leaf`
- `7a.q.twins_equally_alike`

The other questions corrected in that round changed only in their hint or explanation. A blind file doesn't show those, so nobody has reread them since.

## Changed beyond the checkers' wording

- **Replaced:** `1c.q.mixed_virus` was too close to a published test item. `1c.q.two_altered_coats` takes its place.
- **Replaced:** `2a.q.antibiotic_side_effect` and `1b.q.antibiotic_side_effect` gave each other away. Neither was released. `2a.q.lost_mitochondria` takes the place of the first.
- **Key moved:** `2c.q.silent_growth_factors` now asks about adding the signal instead of blocking it, so its key went from d to a. It is the only key that changed.
- **Released questions:** no key or letter changed. Five have a reworded prompt or option, with the reasons in [question_changes.json](question_changes.json).

## Limits

- Most sources are OpenStax sections. A check shows that each supporting quote is in the cited section, not that it was read correctly.
- Second sources were mostly read as search summaries, not as full papers.
