# Starter question review sheet

Status: **second blind check still to come for 73 questions**, and no human review. Data: [`questions/`](questions). Format and rules: [questions.md](questions.md).

A model wrote these questions and other model passes checked them. That reduces mistakes. It does not guarantee accuracy.

## Where each group stands

A blind check means that a separate agent answered every question without the key, then judged the key, hint, explanation and sources.

| Categories | Questions | Blind check | Second model |
|---|---|---|---|
| Released: parts of 1B, 1D, 2C, 3A, 4C, 5D, 5E, 6B | 80 | 80 of 80 keys agreed | 80 of 80 agreed, 13 questions corrected |
| 1A to 2C, the rest | 170 | 170 of 170 agreed, 17 corrected, 1 dropped and replaced | Not done |
| 3A, 3B, 6A to 6C, the rest | 135 | 135 of 135 agreed, 22 corrected | Not done |
| 4A to 5E, the rest | 165 | 165 of 165 agreed, 11 corrected | 165 of 165 agreed, 12 corrected |
| 7A to 10A | 145 | 145 of 145 agreed, 39 corrected | 145 of 145 agreed, 12 corrected |
| **Total** | **695** | 5 for each of the 139 broad topics | |

One question, `5e.q.which_way_from_here`, was corrected once for both checks.

## Still to come

- **Second blind check.** 73 questions have a prompt or options that changed after their own blind check, or are new since then. Whoever applied the corrections did not certify them. The files say `source-checked` because the app loads nothing else, so don't release them until this check passes.
- **Second model** for 1A to 2C, 3A, 3B and 6A to 6C.
- Corrected hints and explanations are not in the blind file, because it shows only prompts and options.

## Changed beyond the checkers' wording

- **Replaced:** `1c.q.mixed_virus` was too close to a published test item. `1c.q.two_altered_coats` takes its place.
- **Replaced:** `2a.q.antibiotic_side_effect` and `1b.q.antibiotic_side_effect` gave each other away. Neither was released. `2a.q.lost_mitochondria` takes the place of the first.
- **Key moved:** `2c.q.silent_growth_factors` now asks about adding the signal instead of blocking it, so its key went from d to a. It is the only key that changed.
- **Released questions:** no key or letter changed. Two have reworded options, with reasons in [question_changes.json](question_changes.json). Three have only a reworded prompt: `2c.q.anaphase_duration`, `5d.q.tosylate_or_bromide` and `5e.q.product_switches_on_warming`. They need a reason too once the check also covers prompts.

## Limits

- Most sources are OpenStax sections. A check shows that each supporting quote is in the cited section, not that it was read correctly.
- Second sources were mostly read as search summaries, not as full papers.
