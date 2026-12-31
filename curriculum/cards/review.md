# Card review sheet

Status: **pending human review**. Claude Opus 5.6 wrote these cards, then tied each one to a textbook passage and reworded or removed those the passage didn't support. **It has not certified its own work.** A separate agent still has to check the cards blind.

## Where things stand

| | 1A | 1D | Total |
|---|---|---|---|
| Before | 140 | 247 | 387 |
| Kept, prompt and answer unchanged | 43 | 101 | 144 |
| Reworded or narrowed | 51 | 91 | 142 |
| Removed | 46 | 55 | 101 |
| **Now** | **94** | **192** | **286** |
| Typed / reveal | 56 / 38 | 92 / 100 | 148 / 138 |
| Core | 39 | 60 | 99 |
| Drawings still needed | 7 | 8 | 15 |

Of the 144 kept cards, 79 have a new explanation, because the old one said more than the passage did.

## What was checked

- **Quotes.** Every card has at least one exact quote from an OpenStax section in the private library, 668 in all. `fixtures/check_evidence.py` confirms each quote is really there. It can't tell whether the card reads the quote correctly.
- **Claims.** The writer compared each card's prompt, answer and explanation with its quotes.
- **Section choice.** Every quote comes from a section assigned to 1A or 1D. For 33 cards, none comes from the card's own topic; the support is in a neighboring topic's section.
- **Copying.** No tracked text shares eight or more words in a row with the library.

Not checked:

- The Wikipedia and LibreTexts pages kept as second sources on 116 cards were not reopened.
- The 15 drawing descriptions were not re-sourced. Some ask for things that no card covers now, such as double-reciprocal plots and gels with a reducing agent.

## Gaps to fill

The assigned OpenStax sections don't cover these, so their cards were removed. Don't reuse the IDs for other facts; restore a card under its old ID once a trusted source supports it.

Five may only need a wider topic map, because OpenStax sections assigned to other categories appear to support them: `1a.trypsin_specificity`, `1a.phosphorylated_residues`, `1d.one_center_difference`, `1d.free_fatty_acid_carrier` and `1d.respiratory_quotient_fat`.

| Topic | Missing |
|---|---|
| Enzyme kinetics | Km, Vmax, the Michaelis-Menten equation, catalytic efficiency, double-reciprocal plots. Only turnover number is left. |
| Enzyme inhibition | Uncompetitive, mixed and irreversible inhibition, transition state analogs, effects on Km |
| Ligand binding and cooperativity | Kd, Hill coefficient, T and R states |
| Protein electrophoresis | SDS-PAGE, reducing and native gels, isoelectric focusing |
| Protein structure | Cystine, disulfide location and reducing agents, domains, proline, turns, collagen's triple helix, the hydrophobic effect, amyloid, trypsin's cutting sites, absorbance at 280 nm |
| Other enzymes and motors | Kinesin and dynein, translocases, apoenzyme and holoenzyme, which residues are phosphorylated |
| ATP yield | ATP per NADH, FADH₂, acetyl-CoA and palmitate; protons pumped and used |
| Sugars | The words epimer and dihydroxyacetone as the simplest ketose, and why glycogen's branches help |
| Glucose pathways | Fructose 2,6-bisphosphate control, AMPK, the cost and activation of gluconeogenesis, the two phases of the pentose phosphate pathway, entry of fructose and galactose |
| Glycogen | UDP-glucose, glycogenin, branching and debranching enzymes, control by calcium, AMP and glucose |
| Lipids | VLDL, LDL and HDL jobs, hormone-sensitive lipase, albumin, carnitine transport control, activation cost, unsaturated fats, control of acetyl-CoA carboxylase |
| Amino acid breakdown | Glutamate dehydrogenase, ammonia transport, glucogenic and ketogenic amino acids |
| Mitochondria | ATP synthase parts, oligomycin, thermogenin, cytochrome c and caspases in apoptosis |
| Fuel use | Heart at rest, muscle by intensity, respiratory quotient, leptin resistance |

## Where sources disagree

- **ATP per glucose.** The textbook gives 36, using 3 ATP per NADH and 2 per FADH₂. Many current sources give 30 to 32. No card states a total.
- **Cofactor.** One OpenStax book uses it for metal ions only, and another includes coenzymes. `1a.cofactor_terms` says so.
- **Enzyme classes.** The textbook lists six. The current list has a seventh, translocases.

## Look at these first

- `1a.inactive_precursor_name`: the answer shown is "proenzyme", the textbook's word. "Zymogen" is also accepted and is the more common exam term.
- `1a.noncompetitive_effect` and `1a.competitive_effect`: correct as far as they go, but silent about Km.
- `1d.palmitate_rounds`, `1d.glucose_c4_epimer` and `1d.tenfold_k_energy`: worked out from the passage, which doesn't state the answer in those words.
- `1d.nad_transfer_ion`: rests on a passing comparison in the text.
- `1d.hunger_hormone` and `1d.pfk1_effectors`: rest partly on table rows.
- `1d.urea_nitrogen_sources`: simplified. It leaves out aspartate as a nitrogen source.
- `1d.rate_controlling_features` and `1d.nonpumping_complex`: these now ask something different from what their IDs suggest.

## Human review

| Reviewer | Date | Cards | Result |
|---|---|---|---|
| | | | |
