# Card review sheet

Status: **pending human review**. Claude Opus 5.6 wrote these cards and checked its own work. A model checking its own cards is not a human review: it can miss the same mistake twice.

## What was checked

| | 1A | 1D | Total |
|---|---|---|---|
| Typed | 71 | 119 | 190 |
| Reveal | 69 | 128 | 197 |
| Cards | 140 | 247 | 387 |
| Drawings still needed | 7 | 8 | 15 |

- **Answering again.** Every prompt was answered without looking at the stored answer, then compared. All 190 typed answers matched and all 198 reveal answers agreed (one reveal card was deleted later). This was a weak test, because the same model had written the cards shortly before, in the same session.
- **Sources.** The cards cite 242 pages: 162 Wikipedia, 53 LibreTexts and 27 OpenStax. All 242 were downloaded. A script pulled the passages closest to each card, and those passages were read. The pages were not read from start to finish.
- **Search results.** No card cites a page that was seen only in search results.
- **Explanations.** All were reread, but not every sentence in them was traced to a source.
- **Single source.** 166 cards have only one source.

## Errors found and fixed

| Card | Problem | Fix |
|---|---|---|
| `1d.atp_in_cells` | Said about -50 kJ/mol; the cited page gives -14 kcal/mol, about -57 kJ/mol. The reason given was also loosely worded. | Gives -50 to -60 kJ/mol and rewords the reason |
| `1d.regulation_timescales` | No opened page stated the timescales | Deleted; don't reuse the ID |
| `1a.ways_to_control_enzymes` | Explanation repeated those timescales | Claim removed |
| `1d.glucagon_actions` | Claim about muscle receptors went beyond its source | Now says receptors are mainly in liver and kidney |
| `1d.liver_vs_muscle_glycogen` | "Roughly a day" was too definite | Now "an overnight fast but not much longer" |
| `1d.glycosidic_hydrolysis` | Unclear phrase about a "free sugar end" | Removed |
| `1d.cycle_first_product` | Prompt contained the answer | Prompt reworded |
| `1a.regulatory_site_name` | An accepted answer was in the prompt | That answer removed |
| `1a.transition_state_analogs` | Nine words in a row matched a cited page | Answer reworded |
| Drafts | Wrong accepted answers: "levo" for the L series, "phosphodiester anhydride" for the ATP linkage, "ketal" for a glucose acetal, "emulsion" for emulsification | Removed |
| About 45 cards | Citations needed changing; in about 25 the cited page didn't state the claim | Better pages cited |

Some LibreTexts pages include summaries and learning goals labeled as written by an AI model. The second source check ignored those blocks.

## Where sources disagree

- **Protons per ATP.** Sources give 3 to 4. `1d.protons_per_atp` uses 4, which includes phosphate transport.
- **Cost of gluconeogenesis.** The card counts 4 ATP and 2 GTP per glucose, starting from pyruvate. One LibreTexts page counts 6 ATP from a different starting point.
- **ATP per NADH and FADH₂.** The cards use 2.5 and 1.5. Older books use 3 and 2.

## Look at these first

A human reviewer should start with these:

- `1d.protons_per_atp`: depends on the convention
- `1d.cycle_rate_limiting_enzyme`: control is shared, so a single answer simplifies it
- `1d.template_vs_nontemplate`: broad prompt
- `1a.ways_to_control_enzymes`: broad list that is hard to self-rate

## Human review

| Reviewer | Date | Cards | Result |
|---|---|---|---|
| | | | |
