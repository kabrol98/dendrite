# Card review sheet

Status: **pending human review**. Claude Opus 5.6 wrote these cards, then tied each one to a textbook passage and reworded or removed those the passage didn't support. A separate agent then checked all 286 blind, and the writer applied its fixes. A re-check then passed the cards with four edits to explanations, which are now in.

## Where things stand

| | 1A | 1D | Total |
|---|---|---|---|
| Before | 140 | 247 | 387 |
| Kept, prompt and answer unchanged | 43 | 100 | 143 |
| Reworded or narrowed | 51 | 92 | 143 |
| Removed | 46 | 55 | 101 |
| **Now** | **94** | **192** | **286** |
| Typed / reveal | 56 / 38 | 92 / 100 | 148 / 138 |
| Core | 40 | 62 | 102 |
| Drawings still needed | 7 | 8 | 15 |

Of the 143 kept cards, 79 have a new explanation, because the old one said more than the passage did.

## Blind check

The checker answered every prompt before seeing the answer. Its answer fully matched the card's on 284 cards and partly matched on 2.

| Result | Cards |
|---|---|
| Keep | 252 |
| Fix | 34 |
| Drop | 0 |

- 33 fixes were applied with the checker's wording.
- All 19 core changes were applied: 11 cards added and 8 removed.
- `1d.futile_cycle` is unchanged. The fix added that the cycle wastes energy, which its only cited passage doesn't say. Wikipedia's "Futile cycle" page does, so it could be added with that source.

Afterwards the writer compared all 286 cards with each other and found one clear contradiction. `1a.allosteric_shift` said inhibitors lower an enzyme's affinity for substrate, but `1a.noncompetitive_effect` describes one that doesn't. It now says they *can* lower it. That change came after the blind check and before the re-check.

## What was checked

- **Quotes.** Every card has at least one exact quote from an OpenStax section in the private library, 678 in all. `fixtures/check_evidence.py` confirms each quote is really there. It can't tell whether the card reads the quote correctly.
- **Claims.** The writer compared each card's prompt, answer and explanation with its quotes.
- **Section choice.** Every quote comes from a section assigned to 1A or 1D, except one for `1d.high_energy_bond_misconception` from Organic Chemistry 1.4. For 33 cards, none comes from the card's own topic; the support is in a neighboring topic's section.
- **Copying.** No tracked text shares eight or more words in a row with the library.

Not checked:

- 127 cards have a Wikipedia or LibreTexts page as a second source. The writer opened only the ones the fixes rely on.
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

The blind check also found true cards that leave out something standard:

| Card | Missing |
|---|---|
| `1d.why_atp_hydrolysis_favorable` | Resonance stabilization of phosphate |
| `1d.why_30_or_32` | The shuttle names, malate-aspartate and glycerol 3-phosphate |
| `1d.pyruvate_kinase_control` | Control by phosphorylation applies to the liver form |
| `1d.glycogen_building_enzyme` | UDP-glucose is the direct substrate |
| `1d.urea_nitrogen_sources` | One of urea's two nitrogens comes from aspartate |
| `1d.binding_change_mechanism` | Rotation also releases finished ATP |
| `1d.uncoupler_effect` | Oxygen use continues, and the energy becomes heat |
| `1d.antioxidant_enzymes` | The enzyme name, catalase |

## Differs from the textbook

Here the card follows a second source or another OpenStax section, because the textbook passage is wrong, too broad or incomplete.

| Card | Textbook passage | Card |
|---|---|---|
| `1a.sigmoidal_curve` | Says the last of hemoglobin's four oxygens is harder to bind | Each oxygen bound makes the rest easier to bind |
| `1d.odd_chain_product` | Has propionyl-CoA becoming succinate | It becomes succinyl-CoA |
| `1d.high_energy_bond_misconception` | Two Biology 2e pages (3.1 and 7.1) credit the energy to bonds breaking | Breaking a bond takes energy; the whole reaction releases it |
| `1a.noncompetitive_effect`, `1a.identify_noncompetitive` | Says the inhibitor keeps substrate from binding | It binds with or without substrate, and Km doesn't change |
| `1a.allosteric_shift` | Says allosteric inhibitors weaken substrate binding | They can, but not all do |
| `1d.pfk1_effectors` | One table lists AMP as both raising and lowering activity | AMP activates |
| `1a.kcat_name` | Gives one typical turnover number | Values vary widely |
| `1a.class_lyase` | Uses an old name, dehydrases | Dehydratases |
| `1d.gluconeogenesis_precursors` | Says the starting materials all have three carbons | Some amino acids enter through the citric acid cycle |
| `1d.cellulose_indigestible` | Says human enzymes can't break beta(1->4) links | True of cellulose; lactase does cut the one in lactose |
| `1d.liver_vs_muscle_glycogen` | Biology 2e 37.3 has glucagon breaking down glycogen in muscle as well as liver | Glucagon acts on the liver, as Anatomy and Physiology 24.5 says |
| `1d.fat_cannot_become_glucose` | Doesn't mention that odd-chain fatty acids are an exception | States the exception |
| `1a.competitive_effect` | Doesn't mention Km | Km rises |
| `1a.inactive_precursor_name` | Uses only "proenzyme" | "Zymogen", with "proenzyme" also accepted |
| `1d.g6pd_deficiency` | Unclear about which form of glutathione protects the cell | The reduced form |
| `1d.capillary_lipase` | Unclear about where the enzyme sits | On capillary walls |

## Where sources disagree

- **ATP per glucose.** The textbook gives 36, using 3 ATP per NADH and 2 per FADH₂. Many current sources give 30 to 32. No card states a total.
- **Cofactor.** One OpenStax book uses it for metal ions only, and another includes coenzymes. `1a.cofactor_terms` says so.
- **Enzyme classes.** The textbook lists six. The current list has a seventh, translocases.

## Look at these first

- Every card under "Differs from the textbook", especially `1a.allosteric_shift`, which changed after the blind check.
- `1d.palmitate_rounds`, `1d.glucose_c4_epimer` and `1d.tenfold_k_energy`: worked out from the passage, which doesn't state the answer in those words.
- `1d.nad_transfer_ion`: rests on a passing comparison in the text.
- `1d.hunger_hormone`: rests partly on a garbled table row.
- `1d.urea_nitrogen_sources`: simplified. It leaves out aspartate as a nitrogen source.
- `1d.rate_controlling_features` and `1d.nonpumping_complex`: these now ask something different from what their IDs suggest.

## Human review

| Reviewer | Date | Cards | Result |
|---|---|---|---|
| | | | |
