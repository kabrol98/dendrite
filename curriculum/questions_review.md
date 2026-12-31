# Starter question review sheet

Status: **39 replacement questions still need both checks**. Every other check is done, but no person has reviewed the questions. Data: [`questions/`](questions). Format and rules: [questions.md](questions.md).

A model wrote these questions and other model passes checked them. That reduces mistakes. It does not guarantee accuracy.

## Where each group stands

These are the first checks of the original 695 questions. 39 of those have since been [replaced](#replaced-for-being-too-close-to-published-exercises).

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

## Replaced for being too close to published exercises

All 695 questions were compared with published textbook exercises, and 39 were too close. Each was withdrawn and replaced under a new ID on the same broad topic, so every topic still has 5. Eight of the 39 had been released.

The writer compared the replacements with the other questions, checked their quotes and reworked their calculations. **They still need a blind check and a second-model check.**

| Category | Withdrawn | Replacement |
|---|---|---|
| 1A | `1a.q.no_atp_left` | `1a.q.atp_that_cant_be_split` |
| 1B | `1b.q.lost_exonuclease` (released) | `1b.q.two_copying_enzymes` |
| 1B | `1b.q.two_purines_face_off` | `1b.q.artificial_base_partner` |
| 1B | `1b.q.topoisomerase_blocked` | `1b.q.nick_frees_helicase` |
| 1B | `1b.q.low_dose_amanitin` | `1b.q.unlabeled_small_rnas` |
| 1C | `1c.q.not_a_simple_repeat` | `1c.q.which_tube_is_mushroom` |
| 1D | `1d.q.count_aldoheptoses` (released) | `1d.q.count_deoxy_sugars` |
| 1D | `1d.q.complex_four_blocked` (released) | `1d.q.detour_around_complex_four` |
| 1D | `1d.q.glucagon_making_tumor` | `1d.q.receptors_always_on` |
| 2A | `2a.q.lots_of_smooth_er` | `2a.q.ribosomes_cut_loose` |
| 2A | `2a.q.torn_cartilage` | `2a.q.drug_misses_cartilage` |
| 2B | `2b.q.film_on_a_catheter` | `2b.q.strain_without_slime` |
| 2C | `2c.q.athlete_on_testosterone` | `2c.q.brain_blind_to_testosterone` |
| 2C | `2c.q.hcg_doesnt_work` | `2c.q.hcg_without_an_embryo` |
| 3A | `3a.q.same_messenger_two_tissues` (released) | `3a.q.swapped_kinase` |
| 3B | `3b.q.tracer_in_the_foot` | `3b.q.node_above_the_collarbone` |
| 3B | `3b.q.testosterone_shots` | `3b.q.one_testis_left` |
| 3B | `3b.q.steady_progestin` | `3b.q.corpus_luteum_removed` |
| 3B | `3b.q.washed_out_atp` | `3b.q.phosphate_held_by_myosin` |
| 3B | `3b.q.slow_knee` | `3b.q.vessels_kept_out` |
| 4C | `4c.q.membrane_field` (released) | `4c.q.widening_the_gap` |
| 4C | `4c.q.internal_resistance` (released) | `4c.q.lamp_then_motor` |
| 4D | `4d.q.narrowing_a_slit` | `4d.q.same_band_new_color` |
| 4D | `4d.q.filter_slipped_between` | `4d.q.turned_and_turned_back` |
| 4D | `4d.q.alcohol_becomes_ketone` | `4d.q.band_that_should_be_gone` |
| 4D | `4d.q.c4h10o_two_signals` | `4d.q.doublet_becomes_singlet` |
| 4E | `4e.q.same_electrons_different_size` | `4e.q.one_gains_one_loses` |
| 5A | `5a.q.more_soluble_in_acid` | `5a.q.two_salts_in_acid` |
| 5D | `5d.q.no_self_aldol` (released) | `5d.q.methyl_in_the_wrong_place` |
| 5D | `5d.q.acid_for_phenylalanine` | `5d.q.butanoic_acid_to_amino_acid` |
| 5D | `5d.q.share_of_alpha_form` | `5d.q.rotation_of_the_beta_form` |
| 5D | `5d.q.mannose_from_glucose` | `5d.q.deuterium_lost_from_carbon_two` |
| 5D | `5d.q.ester_and_excess_grignard` | `5d.q.too_little_grignard` |
| 5D | `5d.q.reducing_an_amide` | `5d.q.amide_for_an_amine` |
| 5D | `5d.q.electrons_from_purine_nitrogens` | `5d.q.sulfur_and_two_nitrogens` |
| 5E | `5e.q.freezing_and_entropy` (released) | `5e.q.strands_that_pair_up` |
| 6A | `6a.q.half_cut_cord` | `6a.q.cyst_in_the_cord` |
| 6C | `6c.q.steady_heart_still_afraid` | `6c.q.button_and_heartbeat` |
| 7A | `7a.q.bored_but_comfortable` | `7a.q.arcade_then_quiet_park` |

## Changed beyond the checkers' wording

- **Replaced:** `1c.q.mixed_virus` was too close to a published test item. `1c.q.two_altered_coats` takes its place.
- **Replaced:** `2a.q.antibiotic_side_effect` and `1b.q.antibiotic_side_effect` gave each other away. Neither was released. `2a.q.lost_mitochondria` takes the place of the first.
- **Key moved:** `2c.q.silent_growth_factors` now asks about adding the signal instead of blocking it, so its key went from d to a. It is the only key that changed.
- **Released questions:** no key or letter changed. Five have a reworded prompt or option, with the reasons in [question_changes.json](question_changes.json).

## Limits

- Most sources are OpenStax sections. A check shows that each supporting quote is in the cited section, not that it was read correctly.
- Second sources were mostly read as search summaries, not as full papers.
