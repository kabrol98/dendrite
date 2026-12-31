# Card review sheet

Status: **pending human review**. Claude Opus 5.6 wrote these cards, then tied each one to a textbook passage and reworded or removed those the passage didn't support. A separate agent then checked all 286 blind, and the writer applied its fixes. A re-check then passed the cards with four edits to explanations, which are now in. Last, a second model reviewed all 286, and its 45 findings were applied. A fresh agent rechecked those changes and found no false facts; its few edits are in, and one duplicate card is gone.

## Where things stand

| | 1A | 1D | Total |
|---|---|---|---|
| Before | 140 | 247 | 387 |
| Kept, prompt and answer unchanged | 43 | 99 | 142 |
| Reworded or narrowed | 51 | 92 | 143 |
| Removed | 46 | 56 | 102 |
| **Now** | **94** | **191** | **285** |
| Typed / reveal | 56 / 38 | 92 / 99 | 148 / 137 |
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

## Second-model review

A different model reviewed all 286 cards and reported 45 findings on 44 cards. The agent applying them checked each factual one against the library or a second source. None was rejected outright, but most were applied in simpler words than the reviewer suggested.

- **Wrong or misleading facts.** 28 findings changed what a card says, asks or accepts. Eight of those cards are core.
- **Accepted answers.** 17 findings added missing forms. All 148 typed cards were then checked for the same gaps, such as combined names, spaces for hyphens, superscripts and units. "C ascorbate" and its variants were left out as unnatural.
- **Answers no longer accepted.** Chaperonin, "feedback" on its own and the carnitine shuttle, from the findings. The wider check also removed polyubiquitin (`1a.degradation_tag`) and hepatocytes (`1d.ketone_making_organ`), which name something other than what is asked.
- **Glucagon and fat.** `1d.glucagon_actions` and `1d.glycerol_fate` no longer say glucagon drives fat breakdown. The textbook says it does, but its role in people is disputed, so the cards say nothing either way.
- **Overlap.** `1d.cycle_rate_limiting_enzyme` (core) now asks for the enzymes that both release CO₂ and control the cycle. `1d.co2_releasing_steps` (not core) had the same answer, so it was removed.

The reviewer's own sources were mostly journal articles, which were not opened. The changes rest on the library, Wikipedia, one LibreTexts page and one NIDDK page, all read. Some changed cards therefore lean on Wikipedia.

## What was checked

- **Quotes.** Every card has at least one exact quote from an OpenStax section in the private library, 681 in all. `fixtures/check_evidence.py` confirms each quote is really there. It can't tell whether the card reads the quote correctly.
- **Claims.** The writer compared each card's prompt, answer and explanation with its quotes.
- **Section choice.** Every quote comes from a section assigned to 1A or 1D, except one for `1d.high_energy_bond_misconception` from Organic Chemistry 1.4. For 33 cards, none comes from the card's own topic; the support is in a neighboring topic's section.
- **Copying.** No tracked text shares eight or more words in a row with the library.

Not checked:

- 140 cards have a Wikipedia or LibreTexts page as a second source. Only the ones the fixes rely on were opened.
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

The blind check also found true cards that leave out something standard. Four have since been fixed. These remain:

| Card | Missing |
|---|---|
| `1d.why_atp_hydrolysis_favorable` | Resonance stabilization of phosphate |
| `1d.glycogen_building_enzyme` | UDP-glucose is the direct substrate |
| `1d.binding_change_mechanism` | Rotation also releases finished ATP |
| `1d.uncoupler_effect` | Oxygen use continues, and the energy becomes heat |

## Differs from the textbook

Here the card follows a second source or another OpenStax section, because the textbook passage is wrong, too broad or incomplete.

| Card | Textbook passage | Card |
|---|---|---|
| `1a.sigmoidal_curve` | Says the last of hemoglobin's four oxygens is harder to bind | Each oxygen bound makes the rest easier to bind |
| `1d.odd_chain_product` | Has propionyl-CoA becoming succinate | It becomes succinyl-CoA |
| `1d.high_energy_bond_misconception` | Two Biology 2e pages (3.1 and 7.1) credit the energy to bonds breaking | Breaking a bond takes energy; the whole reaction releases it |
| `1a.noncompetitive_effect`, `1a.identify_noncompetitive` | Says the inhibitor keeps substrate from binding | It binds with or without substrate, and Km doesn't change |
| `1a.allosteric_shift` | Says activators strengthen substrate binding and inhibitors weaken it | Either can change binding, speed or both |
| `1d.pfk1_effectors` | One table lists AMP as both raising and lowering activity | AMP activates |
| `1a.kcat_name` | Gives one typical turnover number, and doesn't say the enzyme must be saturated | Values vary widely, and the prompt says saturated |
| `1a.class_lyase` | Uses an old name, dehydrases | Dehydratases |
| `1d.gluconeogenesis_precursors` | Says the starting materials all have three carbons | Some amino acids enter through the citric acid cycle |
| `1d.cellulose_indigestible` | Says human enzymes can't break beta(1->4) links | True of cellulose; lactase does cut the one in lactose |
| `1d.liver_vs_muscle_glycogen` | Biology 2e 37.3 has glucagon breaking down glycogen in muscle as well as liver | Glucagon acts on the liver, as Anatomy and Physiology 24.5 says |
| `1d.fat_cannot_become_glucose` | Doesn't mention that odd-chain fatty acids are an exception | States the exception |
| `1a.competitive_effect` | Doesn't mention Km | Km rises |
| `1a.inactive_precursor_name` | Uses only "proenzyme" | "Zymogen", with "proenzyme" also accepted |
| `1d.g6pd_deficiency` | Unclear about which form of glutathione protects the cell | The reduced form |
| `1d.capillary_lipase` | Unclear about where the enzyme sits | On capillary walls |
| `1a.folding_helpers` | Uses "chaperonins" as another word for chaperones | Chaperonins are one family, so not accepted |
| `1a.kinase_metal` | Says magnesium neutralizes ATP's negative charge | Shields part of it |
| `1a.feedforward_activation`, `1a.kinase_phosphatase_phosphorylase`, `1d.pyruvate_kinase_control` | Describes pyruvate kinase control without naming a form | The liver form |
| `1d.why_30_or_32` | Says the liver uses NAD+ and the brain uses FAD | Names the two shuttles and assigns no tissue |
| `1d.rate_controlling_features` | Says two enzymes keep a reaction from reaching equilibrium | They let the cell favor one direction and limit waste |
| `1d.glucagon_actions`, `1d.glycerol_fate` | Says glucagon stimulates fat breakdown | Leave it out |
| `1d.ketoacidosis` | Says all three ketone bodies make blood more acidic | Two are acids; acetone is not |
| `1d.urea_nitrogen_sources` | Makes urea from ammonium and CO2 only | One nitrogen comes from aspartate |
| `1d.antioxidant_enzymes` | Has peroxisomes neutralizing free radicals | Catalase breaks down hydrogen peroxide |
| `1d.insulin_resistance` | Says beta cells make no insulin in type 1 diabetes | Little or none |

## Where sources disagree

- **ATP per glucose.** The textbook gives 36, using 3 ATP per NADH and 2 per FADH₂. Many current sources give 30 to 32. No card states a total.
- **Cofactor.** One OpenStax book uses it for metal ions only, and another includes coenzymes. `1a.cofactor_terms` says so.
- **Enzyme classes.** The textbook lists six. The current list has a seventh, translocases.

## Look at these first

- Every card under "Differs from the textbook", especially `1a.allosteric_shift`, which changed after the blind check and again after the second-model review.
- Every other card changed after the second-model review, since none has been rechecked.
- `1d.palmitate_rounds`, `1d.glucose_c4_epimer` and `1d.tenfold_k_energy`: worked out from the passage, which doesn't state the answer in those words.
- `1d.nad_transfer_ion`: rests on a passing comparison in the text.
- `1d.hunger_hormone`: rests partly on a garbled table row.
- `1d.rate_controlling_features` and `1d.nonpumping_complex`: these now ask something different from what their IDs suggest.

## Core cards for 5B, 5C, 5D and 5E

Written by Claude Opus 5.6. **The blind check by a separate agent is still to come**, so nothing here counts as checked yet.

| | 5B | 5C | 5D | 5E | Total |
|---|---|---|---|---|---|
| Core | 24 | 12 | 31 | 24 | 91 |
| Not core | 5 | 3 | 9 | 5 | 22 |
| Typed / reveal | 19 / 10 | 6 / 9 | 22 / 18 | 16 / 13 | 63 / 50 |
| Drawings needed | 5 | 3 | 6 | 5 | 19 |

Every topic in the four categories has a card or a card under it. Every card has at least one library quote, and the script finds each quote in the library. No wording shares eight words in a row with the library.

The writer compared the cards with each other and with 1A and 1D and found no duplicates or contradictions. Reducing sugars, sugar rings, ubiquinone, free energy and Q against K stay in 1D.

### Filled from outside the library

The library covers laboratory separations only in passing. For these cards the main fact rests on two outside sources that agree. The library quote only gives background.

| Card | Outside sources |
|---|---|
| `5c.rf_calculation`, `5c.silica_polarity_order` | Nichols lab techniques text (LibreTexts), Wikipedia |
| `5c.reversed_phase_last`, `5c.size_exclusion_first`, `5c.cation_exchange_binding`, `5c.affinity_method` | Fundamentals of Biochemistry (LibreTexts), Wikipedia |
| `5c.gas_chromatography_order` | Nichols, Chemguide |
| `5c.when_fractional` | Nichols for close boiling points. The 25 °C guide is from Wikipedia alone. |
| `5d.strecker_carbon_source` | Wikipedia names cyanide. Roberts and Caserio (LibreTexts) only says the first step resembles cyanohydrin formation. |
| `5d.kinetic_enolate` | Soderberg (LibreTexts), Wikipedia |
| `5d.beta_lactam_reactivity` | OpenStax's own feature on LibreTexts, left out of the library, and Wikipedia |

Outside sources also support PCC in `5d.mild_oxidation_product`, vacuum distillation, and part of the extraction and Gabriel cards.

## Cells and molecules: 1B, 1C, 2A, 2B and 2C

Status: **written by Claude Opus 5.6 on 2026-12-31. The blind check is still to come.** This section also covers nine new cards in 1A and 1D. No existing card changed. The sections above predate these cards.

| | 1B | 1C | 2A | 2B | 2C | Total | New in 1A | New in 1D |
|---|---|---|---|---|---|---|---|---|
| Core | 48 | 30 | 31 | 21 | 26 | **156** | 5 | 3 |
| Not core | 15 | 3 | 6 | 5 | 7 | **36** | 1 | 0 |
| Typed | 36 | 16 | 19 | 13 | 20 | **104** | 2 | 2 |
| Reveal | 27 | 17 | 18 | 13 | 13 | **88** | 4 | 1 |
| Drawings needed | 3 | 3 | 3 | 3 | 3 | **15** | 0 | 0 |

Every topic in the five categories has at least one core card. Every new card has at least one exact quote from the library. For the cards under "Filled from outside the library", that quote covers only part of the fact, or only the background.

## Behavior and society cards (7A to 10A)

Status: **pending human review**. Claude Opus 5.6 wrote these cards. The separate blind check is **still to come**, so none of them has been checked by anyone but the writer. The sections above are only about 1A and 1D.

| | 7A | 7B | 7C | 8A | 8B | 8C | 9A | 9B | 10A | Total |
|---|---|---|---|---|---|---|---|---|---|---|
| Core | 38 | 22 | 26 | 12 | 10 | 19 | 24 | 16 | 15 | **182** |
| Not core | 15 | 1 | 1 | 2 | 2 | 7 | 3 | 4 | 1 | **36** |
| Typed | 28 | 16 | 16 | 8 | 10 | 13 | 14 | 10 | 10 | **125** |
| Reveal | 25 | 7 | 11 | 6 | 2 | 13 | 13 | 10 | 6 | **93** |

### What the writer did

- Every card has at least one exact quote from the private OpenStax library. For the cards listed under "Filled from outside the library", that quote gives only context, and the claim rests on two outside sources.
- Some other cards have one outside source for a detail or a doubtful claim. Most of these are Wikipedia pages.
- The writer compared the cards with each other and with 1A and 1D. One card on leptin was removed because `1d.satiety_hormone` already covers it.
- Theories are credited to their authors where they are contested, and group differences are described as results of social conditions.

### Filled from outside the library

| Category | Cards |
|---|---|
| 7A | `7a.somatic_vs_illness_anxiety`, `7a.incentive_theory` |
| 7B | `7b.social_facilitation`, `7b.taboo`, `7b.mass_hysteria`, `7b.fad` |
| 7C | `7c.dishabituation`, `7c.instinctive_drift`, `7c.escape_vs_avoidance` |
| 8A | `8a.zpd`, `8a.i_and_me` |
| 8B | `8b.stereotype_threat` |
| 8C | `8c.role_exit`, `8c.front_stage`, `8c.game_theory` (partly) |
| 9A | `9a.teacher_expectancy` (partly) |
| 9B | `9b.racialization`, `9b.total_fertility_rate`, `9b.push_vs_pull`, `9b.relative_deprivation`, `9b.suburbanization` |
| 10A | `10a.residential_segregation` (partly), `10a.food_desert`, `10a.ses_components`, `10a.horizontal_mobility`, `10a.social_exclusion` |


### Differs from the textbook

| Card | Textbook passage | Card |
|---|---|---|
| `5b.hydrogen_bond_donor_atoms` | Organic Chemistry 2.12 names only oxygen and nitrogen | Adds fluorine, as Chemistry 10.1 does |
| `5e.first_law_equation` | The physics book has W as work done by the system; the chemistry book has w as work done on it | Uses the physics form and explains the other |
| `5d.acids_that_decarboxylate` | Says losing CO₂ is unique to acids with a second carbonyl | Says only that such acids lose it easily |
| `5d.sn1_intermediate` | Describes the product as a 50:50 mixture | Says mostly racemic |
| `5d.mild_oxidation_product` | Uses Dess-Martin periodinane and says chromium reagents are now rare | Also names PCC, which is still common in courses |

### Gaps

- **Protein purification:** specific activity, percent yield, salting out, and measuring protein by absorbance or dye. The library has nothing on specific activity, so it has no card.
- **5D:** vitamins A, D and E, and lactones and lactams beyond the one penicillin card. Cyanohydrins, enamines and Grignard reagents have no card of their own.
- **5E:** thermal expansion, the zeroth and third laws, the critical point and heat engines have no card. The library covers them; they were left out to keep the set small.

### Look at these first

- `5c.when_fractional` and `5d.strecker_carbon_source`: thin sourcing, described above.
- `5b.force_strength_order`: true for molecules of similar size only.
- `5e.order_from_doubling` and `5e.reverse_barrier`: worked out from the passage, which doesn't give these numbers.
- `5d.favored_tautomer` and `5c.distillation_property`: accept "ketone", and "vapor pressure" or "volatility". Check that these are fair.

## Body systems and mind: 3A, 3B, 6A, 6B, 6C

Status: **pending human review**. Claude Opus 5.6 wrote these cards. The separate blind check is still to come.

| | Core | Core typed / reveal | Not core | Not core typed / reveal |
|---|---|---|---|---|
| 3A | 47 | 26 / 21 | 15 | 7 / 8 |
| 3B | 64 | 34 / 30 | 19 | 8 / 11 |
| 6A | 25 | 17 / 8 | 4 | 0 / 4 |
| 6B | 26 | 16 / 10 | 4 | 2 / 2 |
| 6C | 10 | 4 / 6 | 1 | 0 / 1 |
| **Total** | 172 | 97 / 75 | 43 | 17 / 26 |

Every topic that takes cards in these categories has at least one. Each card has at least one exact quote from the private library, and `fixtures/check_evidence.py` found every quote. No card text shares eight or more words in a row with the library. The writer compared these cards with each other and with 1A and 1D, then dropped or rewrote the duplicates found.

### Filled from outside the library

The library doesn't cover the main point of these cards well enough, so they rest on outside sources. Their library quotes support only the background.

| Card | Sources |
|---|---|
| `6a.size_constancy` | APA Dictionary of Psychology, Wikipedia |
| `6a.filter_vs_attenuation` | Noba, Wikipedia |
| `6a.practice_frees_attention` | Noba, Wikipedia |
| `6a.signal_detection_errors` | Noba, Wikipedia |
| `6b.serial_position` | APA Dictionary of Psychology, Wikipedia. The reason for each effect comes from Wikipedia alone |
| `6b.conduction_aphasia` | APA Dictionary of Psychology, Wikipedia. The brain area comes from Wikipedia alone |

### Problems found in the textbooks

"Checked" means the writer opened a second source. The others rest on general knowledge or on another OpenStax passage, so the checker should confirm them.

| Passage | Problem | What the cards do |
|---|---|---|
| Anatomy and Physiology 17.5 | Has PTH inhibiting osteoblasts directly | `3a.pth_actions` leaves osteoblasts out |
| Anatomy and Physiology 16.2 | Ties conduction aphasia to the tract alone. Checked | `6b.conduction_aphasia` says the nearby cortex matters too |
| Psychology 2e 3.4 | Says speech stays sensible after damage to Wernicke's area. It is fluent but often makes little sense | No card uses it |
| Psychology 2e 5.3 | Uses "ocular dominance" for cells that prefer a line's angle. It means favoring one eye. Checked | No card uses it |
| Biology 2e 35.2 | Places the IPSP on the presynaptic membrane instead of the postsynaptic one | `3a.epsp_vs_ipsp` doesn't repeat it |
| Anatomy and Physiology 12.5 | A caption has the G protein splitting ATP instead of GTP | The 3A cards say GTP |
| Anatomy and Physiology 26.4 | A caption has blood pH falling when CO₂ is removed. It rises | `3b.hyperventilation_ph` says it rises |
| Biology 2e 41.5 | Says no sodium is reabsorbed without aldosterone. Most is reabsorbed earlier in the nephron | No card makes the claim |
| Biology 2e 38.1 | Calls a sea star's skeleton hydrostatic. It has an internal skeleton of hard plates. Checked | `3b.skeleton_types` uses earthworms |
| Anatomy and Physiology 21.3 | Puts positive selection in T cells that have neither CD4 nor CD8. It happens once they have both | `3b.self_tolerance` covers only negative selection |

### Simplified on purpose

- `3b.capillary_forces` uses the simple model, with fluid leaving near the arterial end and returning near the venous end. In many tissues, most of it returns through lymph.
- `6c.expressions_and_culture` says how universal facial expressions are is still debated. The textbook is more certain.
- Piaget's stages and the emotion theories are given as their authors proposed them.

### Look at these first

- The six cards filled from outside the library.
- `6b.fluid_vs_crystallized`: when fluid ability starts to decline depends on the test and the study.
- `6b.depressant_transmitter`: alcohol also acts on other receptors.
- `6c.fast_and_slow_stress`: "within seconds" is general knowledge, not a quoted claim.
- `6a.sense_labels`: the example of pressing on a closed eye is general knowledge.
- `3b.universal_donor_type`: also accepts "O negative", although the question asks only for the ABO type.
- `3b.heart_cell_junctions` and `3a.electrical_synapse_channels`: different questions with the same answer.

Not covered: Broca's and Wernicke's areas have no card here, because they fit the behavior categories better.

## Physics and general chemistry: 4A to 4E and 5A

Status: **pending human review**. Claude Opus 5.6 wrote these cards from the library passages. The blind check by a separate agent is **still to come**.

| | 4A | 4B | 4C | 4D | 4E | 5A | Total |
|---|---|---|---|---|---|---|---|
| Core | 24 | 20 | 22 | 25 | 24 | 19 | 134 |
| Not core | 4 | 4 | 7 | 8 | 5 | 5 | 33 |
| Typed | 17 | 17 | 17 | 17 | 18 | 12 | 98 |
| Reveal | 11 | 7 | 12 | 16 | 11 | 12 | 69 |
| Drawings needed | 3 | 2 | 3 | 4 | 2 | 2 | 16 |

Every topic in these categories has at least one card.

### What the writer checked

- Every card has at least one exact quote from the library. For the cards in the next table, that quote covers only background, and the main fact rests on the outside sources.
- A script recomputed the numbers and scaling factors on the cards. The writer checked units and signs by reading.
- Library passages were found by searching each section, not by reading every section in full. Something useful may have been missed.

### Filled from outside the library

Each has two outside sources that agree. The quotes were on the live pages on 2026-12-30.

| Card | Fact the library doesn't state plainly |
|---|---|
| `4a.velocity_graph_area` | The area under a velocity-time graph is displacement |
| `4b.cp_greater_than_cv` | Why heating at constant pressure takes more heat |
| `4c.conductivity_name` | Conductivity is the reciprocal of resistivity |
| `4c.electrode_signs` | The anode is positive in an electrolytic cell |
| `4c.electron_flow_direction` | Electrons flow from anode to cathode |
| `4d.polarizer_half_intensity` | An ideal polarizer passes half of unpolarized light |
| `4d.circular_polarization` | How the field behaves in circular polarization |
| `4d.ir_active_vibration` | A vibration must change the dipole moment to absorb infrared |
| `5a.normality_calc` | Normality |

### Differs from the textbook

| Card | Textbook passage | Card |
|---|---|---|
| `5a.blood_buffer` | Gives 7.35 as the pKa of blood's buffer, but uses 6.4 for carbonic acid on the same page | Gives only blood's normal pH, about 7.4 |
| `4e.beta_minus_change` | One physics page first calls the particle given off with the electron a neutrino, then corrects it | Antineutrino |
| `4b.stp_molar_volume` | Uses 1 atm for standard pressure; IUPAC now uses 1 bar | States 0 °C and 1 atm in the prompt |
| `4e.photoelectron_energy` | Mostly says "binding energy" | "Work function", the more common name |
| 4D conventions | Pages give different limits for visible light | About 400 to 700 nm |

### Look at these first

- `4c.electrode_signs` and `4c.electron_flow_direction`: core cards whose main fact comes from outside the library.
- `4c.right_hand_rule_direction`: depends on picturing the page. A drawing would be better.
- `4d.absorbed_vs_seen_color`: color names are fuzzy, so a fair answer could be marked wrong.
- `4d.alcohol_ir_band`: accepts both "hydroxyl" and "alcohol".
- `5a.strong_acids_list`: some lists have seven. The explanation mentions chloric acid.
- `4a.wave_speed_equation`, `4b.ideal_gas_law`, `4e.iron_ion_configuration`, `5a.ksp_from_solubility`: typed formulas, which can be written in many ways.

| `1d.atp_per_nadh`, `1d.atp_per_fadh2`, `1d.glucose_atp_range` | Uses 3, 2 and 36 | Uses 2.5, 1.5 and 30 to 32 |
| `2a.receptor_uptake_coat` | Also gives clathrin a role in phagocytosis | Names clathrin only for receptor-mediated uptake |
| `2a.cilium_motor` | Calls the central pair of a cilium a doublet | Two single microtubules |
| `2a.resting_potential_ion` | Credits the resting potential mainly to the pump | K+ leaking out sets it, and the pump keeps up the gradient |
| `2a.three_filaments` | One page describes intermediate filaments as keratin only | Keratin is one of several |
| `2c.totipotent_vs_pluripotent` | One page calls the inner cell mass totipotent | Pluripotent, as another page of the same book implies |
| `2c.oocyte_pauses` | Biology 2e 43.5 has the egg finish meiosis before fertilization | It finishes only if fertilized, as Anatomy and Physiology 28.1 says |
| `1c.two_gene_cross_ratio` | Says every allele combination is equally likely | States that the genes are unlinked |

### Filled from outside the library

Each fact has two public sources unless the table says otherwise.

| Topic | Cards |
|---|---|
| Enzyme kinetics | `1a.km_name`, `1a.vmax_name`, `1a.doubling_enzyme` |
| Enzyme inhibition | `1a.uncompetitive_effect`, `1a.mixed_effect`, `1a.irreversible_inhibition` |
| ATP yield | `1d.atp_per_nadh`, `1d.atp_per_fadh2`. For `1d.glucose_atp_range`, only one source states 30 to 32; the second gives the ATP per carrier that leads to it |
| Genetics | `1b.wobble_position`, `1b.gc_content_and_melting` (one source), `1b.amino_acid_swap_mutation`, `1c.penetrance_vs_expressivity`, `1c.inborn_error_of_metabolism`, `1c.mutagen_vs_carcinogen`, `1c.molecular_clock_idea` |
| Bacteria | `2b.growth_curve_phases`, `2b.oxygen_needs`, `2b.jumping_genes` |
| Development | `2c.neighbor_directs_fate` (both sources are Wikipedia), `2c.determined_vs_differentiated` (one) |

These rest mainly on the library and use one or two Wikipedia pages, or one other page, for a detail: `1b.overwinding_relief`, `1b.early_stop_mutation`, `2a.resting_potential_ion`, `2a.cilium_motor`, `2b.bacterial_wall_material`, `2b.gram_positive_vs_negative`, `2b.doubling_time_count`, `2c.oocyte_pauses`, `2c.migrating_neural_cells`, `2c.notochord_role`, `2c.totipotent_vs_pluripotent`, `2c.apoptosis_vs_necrosis` and `2c.permanent_division_stop`.

`1a.km_name`, `1a.doubling_enzyme`, `1a.uncompetitive_effect`, `1a.mixed_effect`, `1a.irreversible_inhibition`, `1d.atp_per_nadh` and `1d.atp_per_fadh2` bring back removed cards under their old IDs, reworded.

### Still missing

- 1A: the Michaelis-Menten equation, catalytic efficiency, double-reciprocal plots, transition state analogs.
- 1D: ATP per acetyl-CoA and per palmitate.
- 1D: `1d.co2_releasing_steps`, an older card, has no quote in the evidence file, so the evidence check fails for 1D. It was left alone.
- 1B: gene amplification. 2C: regeneration.
- Some details in explanations come from general knowledge, not from a quote. Examples are the names of diseases and drugs.

### Look at these first

- `1c.penetrance_vs_expressivity`: the library supports only part of it.
- `1b.wobble_position`: its two outside sources may not be independent.
- `1a.mixed_effect`: only one source says in words which way Km moves. The other gives the equation.
- `1d.glucose_atp_range`: see above. The second source's own text still says 36.
- `2a.osmotic_pressure_of_salt`: worked out from the definition.
- `2c.neighbor_directs_fate` and `2c.determined_vs_differentiated`: thin sourcing.
- `1b.gc_content_and_melting`: base stacking matters as much as the hydrogen bonds the answer names.
- `2b.prokaryote_vs_eukaryote`: says "typical", because some bacteria break the pattern.

| `7a.broca_vs_wernicke` | Says speech stays sensible after damage to Wernicke's area | Speech flows but often lacks meaning |
| `7b.asch_dissenter` | Says conformity nearly disappears with one dissenter | It fell sharply |
| `9b.demographic_transition` | Says birth rates are higher in the second stage | Births stay high while deaths fall |
| `10a.absolute_vs_relative_poverty` | One section defines relative poverty by median income and links it to the official U.S. poverty line, which is a fixed amount for each household size | Uses the other section's definition, the usual standard of living |

### Gaps

- Kelley's covariation model of attribution: no second independent source was found.
- Stem cell treatment for damaged neurons: no card.

### Look at these first

- `7a.incentive_theory`, `7b.taboo` and `8c.game_theory`: the outside sources agree on the idea but don't word it as the card does.
- `7c.escape_vs_avoidance` and `8c.role_exit`: rest on outside sources.
- `8b.stereotype_threat`: studies disagree about the size of the effect.
- `8c.gender_and_emotion`: the evidence is mixed, and the card says so.
- `9b.demographic_transition`: departs from the textbook.
- `9b.racialization`: definitions vary between authors.
- `10a.social_exclusion`: accepts "marginalization", which some authors keep separate.

## Human review

| Reviewer | Date | Cards | Result |
|---|---|---|---|
| | | | |
