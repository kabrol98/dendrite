# Card review sheet

Status: **pending human review**. Claude Opus 5.6 wrote the cards for all 31 categories. Each set, including the 60 newer [gap cards](#gap-cards), had two checks: a separate agent answered every prompt without seeing the answers, and a second model reviewed the cards. The findings then changed the prompt or answer of 50 cards, and both checks were repeated on those. The gap cards were fixed later. The second model answered the eight changed ones again without the answers and agreed with all of them.

## All categories

These are the current counts. Numbers in the older 1A and 1D sections describe those cards when they were checked.

| | Cards | Core | Not core | Typed | Reveal | Drawings needed |
|---|---|---|---|---|---|---|
| 1A | 109 | 47 | 62 | 62 | 47 | 7 |
| 1B | 65 | 48 | 17 | 37 | 28 | 3 |
| 1C | 34 | 29 | 5 | 17 | 17 | 3 |
| 1D | 193 | 65 | 128 | 92 | 101 | 8 |
| 2A | 38 | 30 | 8 | 20 | 18 | 3 |
| 2B | 27 | 21 | 6 | 14 | 13 | 3 |
| 2C | 33 | 26 | 7 | 20 | 13 | 3 |
| 3A | 63 | 45 | 18 | 34 | 29 | 0 |
| 3B | 86 | 57 | 29 | 43 | 43 | 0 |
| 4A | 29 | 24 | 5 | 17 | 12 | 3 |
| 4B | 23 | 19 | 4 | 15 | 8 | 2 |
| 4C | 30 | 22 | 8 | 18 | 12 | 3 |
| 4D | 35 | 25 | 10 | 16 | 19 | 4 |
| 4E | 34 | 24 | 10 | 20 | 14 | 2 |
| 5A | 26 | 19 | 7 | 13 | 13 | 2 |
| 5B | 29 | 24 | 5 | 19 | 10 | 5 |
| 5C | 20 | 12 | 8 | 6 | 14 | 3 |
| 5D | 46 | 30 | 16 | 26 | 20 | 6 |
| 5E | 35 | 24 | 11 | 18 | 17 | 5 |
| 6A | 31 | 24 | 7 | 19 | 12 | 0 |
| 6B | 33 | 26 | 7 | 20 | 13 | 0 |
| 6C | 11 | 10 | 1 | 4 | 7 | 0 |
| 7A | 49 | 27 | 22 | 23 | 26 | 0 |
| 7B | 23 | 18 | 5 | 16 | 7 | 0 |
| 7C | 28 | 25 | 3 | 17 | 11 | 0 |
| 8A | 14 | 10 | 4 | 8 | 6 | 0 |
| 8B | 12 | 10 | 2 | 10 | 2 | 0 |
| 8C | 26 | 12 | 14 | 13 | 13 | 0 |
| 9A | 27 | 16 | 11 | 14 | 13 | 0 |
| 9B | 20 | 8 | 12 | 10 | 10 | 0 |
| 10A | 16 | 9 | 7 | 10 | 6 | 0 |
| **Total** | **1245** | **786** | **459** | **671** | **574** | **65** |

### Checks of the newer sets

| Set | Cards checked | Fixes from the blind check | Taken out of core | Second-model findings |
|---|---|---|---|---|
| 5B to 5E | 113 | 13 | 1 | 26 |
| 3A, 3B, 6A to 6C | 215 | 39 | 7 | 27 |
| 4A to 5A | 167 | 63 | 1 | 37 |
| 1B, 1C, 2A to 2C, and nine cards in 1A and 1D | 201 | 26 | 1 | 24 |
| 7A to 10A | 218 | 14 | 45 | 36 |

The agent applying the findings checked factual changes against the library or a page it opened. These were not applied, or only in part:

- `4a.mechanical_energy_conserved`, `6a.light_on_photoreceptor`: the cards were already right at exam level.
- `3a.electrical_synapse_channels`: still accepts "connexon", which is half of a gap junction channel. "Connexin" is gone, because it names one subunit.
- `5e.area_under_pv_curve`: doesn't accept "work done on the gas" alone, which is wrong for an expansion.
- `6a.sound_receptor_cells`: doesn't accept "outer hair cells" alone, because they mostly amplify.
- `3b.muscle_to_bone_tissue`: doesn't accept "aponeurosis", which is a sheet.
- `1b.amino_acid_swap_mutation`, `2a.water_channel`: the two checks disagreed. "Nonsynonymous" is broader than missense, and "water channels" repeats the prompt, so neither is accepted.
- `5c.when_fractional`: a suggested university source couldn't be opened, so the 25 °C guide still rests on Wikipedia.
- Accepted answers that differ only in notation, or in the space before a unit, were mostly left for the app to handle.

### Duplicates between sets

All cards were compared across categories. These were removed because another card asks the same thing. Their IDs must not be reused.

| Removed | Kept |
|---|---|
| `1d.bile_salt_action` | `3b.bile_role` |
| `1d.fat_absorption_route` | `3b.fat_absorption_route` |
| `1d.appetite_brain_region` | `7a.hypothalamus` |
| `1a.antibody_binding` | `3b.antibody_structure` |
| `4b.surfactant_name` | `3b.surfactant_name` |
| `3b.radius_and_resistance` | `4b.poiseuille_radius` |
| `7a.thalamus_exception` | `6a.smell_skips_thalamus` |
| `2c.sperm_maturation_site` | `3b.sperm_maturation_site` |
| `3b.fertilization_site` | `2c.fertilization_site` |
| `3b.sperm_per_spermatocyte` | `2c.sperm_vs_egg_yield` |
| `2a.voltage_vs_ligand_gated` | `3a.channel_gating` |
| `7a.amygdala` | `6c.fear_structure` |
| `7a.cerebellum` | `3a.cerebellum_role` |
| `7a.adrenal_stress_hormone` | `3a.adrenal_medulla_input` |
| `7a.sympathetic_division` | `3a.autonomic_effects` |

These share an answer or a topic but ask different things, so both stay: `3a.electrical_synapse_channels`, `3b.heart_cell_junctions` and `2a.junction_jobs`; `2a.resting_potential_ion` and `3a.resting_potential_cause`; `3a.knee_jerk_synapse` and `7a.why_reflexes_are_fast`; `1d.enthalpy_sign_heat_release` and `5e.coffee_cup_heat`; `8b.self_fulfilling_prophecy` and `9a.teacher_expectancy`; `6c.expressions_and_culture` and `8c.display_rules`.

### Recheck of the changed cards

Both checks agreed with the prompt and answer of all 50 cards below, and asked for four smaller fixes, which are in:

- `7a.hippocampus`: the explanation says surgery removed much of H.M.'s hippocampus, not all of it.
- `5d.reduced_quinone`: accepts more names, such as "p-hydroquinone". Ten other cards on named compounds were given missing forms such as "L-cysteine".
- `4a.velocity_graph_area`: the explanation says *average* velocity times time.
- `7a.ptsd_group`: the answer gives examples of each kind of symptom without making any one sound required. Only this answer has changed since the recheck, in wording close to the reviewer's.

The cards rechecked:

- **1B:** `1b.gc_content_and_melting`, `1b.strand_repairing`
- **1C:** `1c.two_gene_cross_ratio`
- **2B:** `2b.plus_vs_minus_rna`
- **2C:** `2c.programmed_death`
- **3A:** `3a.adrenal_medulla_input`, `3a.nernst_equation`, `3a.resting_potential_cause`, `3a.resting_potential_value`, `3a.tyrosine_kinase_steps`
- **3B:** `3b.lymph_flow`, `3b.muscle_to_bone_tissue`, `3b.self_tolerance`, `3b.universal_donor_type`
- **4A:** `4a.velocity_graph_area`
- **4B:** `4b.cohesion_name`, `4b.same_temperature_speeds`
- **4C:** `4c.magnetic_force_no_work`
- **4D:** `4d.absorbed_vs_seen_color`
- **4E:** `4e.paramagnetic_name`, `4e.zeff_across_period`
- **5A:** `5a.ksp_from_solubility`
- **5B:** `5b.formal_charge_formula`
- **5D:** `5d.aldol_condensation_product`, `5d.kinetic_enolate`, `5d.prostaglandin_precursor`, `5d.pyridine_vs_pyrrole_basicity`, `5d.reduced_quinone`
- **5E:** `5e.area_under_pv_curve`, `5e.compressing_gas_equilibrium`, `5e.isothermal_energy`
- **6A:** `6a.pain_vs_touch_crossing`, `6a.size_constancy`
- **6B:** `6b.fluid_vs_crystallized`, `6b.skill_memory`
- **6C:** `6c.expressions_and_culture`, `6c.primary_vs_secondary_appraisal`
- **7A:** `7a.depression_neurotransmitters`, `7a.dissociative_identity`, `7a.hippocampus`, `7a.instinct`, `7a.ptsd_group`
- **7B:** `7b.mass_hysteria`, `7b.milgram`
- **7C:** `7c.identify_classical_parts`, `7c.latent_learning`, `7c.modeling_steps`
- **8A:** `8a.gender_identity`
- **9B:** `9b.suburbanization`
- **10A:** `10a.false_consciousness`

### Cards that gave away a question

All cards were compared with all questions in `curriculum/questions`, first by a script that looks for shared words, then by reading the closest pairs. 48 cards repeated a question or stated its answer in the same scenario. They now teach the general fact, under the same ID. The prompt or answer changed in 30; the others, marked *, changed only in the explanation. Every new text has a quote from the private library.

A second model rechecked 46 of them and agreed with 41. Its changes to the other five are in, and it asked for new explanations on two cards that had been left alone, `1d.fermentation_purpose` and `1a.folding_helpers`. `5c.how_to_resolve` no longer asked about resolution, so a new core card, `5c.separating_enantiomers_name`, does. The old one is outside the core, marked `was_core`, so a student who started it keeps its reviews.

- **1A:** `1a.folding_helpers`*
- **1B:** `1b.finding_the_start`*, `1b.instant_error_correction`, `1b.mismatch_vs_excision`, `1b.nucleoside_vs_nucleotide`*
- **1C:** `1c.carrier_frequency`, `1c.somatic_vs_germline`
- **1D:** `1d.cycle_needs_oxygen`, `1d.fasting_fuel_timeline`*, `1d.fat_cannot_become_glucose`, `1d.fermentation_purpose`*, `1d.g6pd_deficiency`, `1d.odd_chain_product`*, `1d.positive_standard_forward`, `1d.uncoupler_effect`, `1d.why_30_or_32`*
- **2A:** `2a.primary_vs_secondary`*
- **2B:** `2b.envelope_origin`*
- **2C:** `2c.oocyte_pauses`*
- **3A:** `3a.reciprocal_inhibition`*
- **3B:** `3b.glomerulus_filter`*
- **4A:** `4a.seesaw_balance`
- **4B:** `4b.continuity_scaling`, `4b.same_temperature_speeds`
- **4C:** `4c.magnetic_force_no_work`, `4c.parallel_motion_force`
- **4D:** `4d.decibel_ratio`, `4d.double_slit_condition`*, `4d.nmr_deshielding`
- **4E:** `4e.ionization_jump`, `4e.iron_ion_configuration`, `4e.mass_defect`, `4e.zeff_across_period`
- **5A:** `5a.hydration_shell`, `5a.neutral_ph_temperature`, `5a.weak_acid_equivalence`
- **5B:** `5b.double_bond_rotation`, `5b.size_and_boiling_point`*
- **5C:** `5c.how_to_resolve`
- **5D:** `5d.alcohol_boiling_point`*, `5d.phenol_vs_alcohol_acidity`, `5d.pyridine_vs_pyrrole_basicity`, `5d.reduced_quinone`
- **6A:** `6a.afterimage_theory`, `6a.sense_labels`*
- **9A:** `9a.manifest_vs_latent`*, `9a.social_constructionism`
- **10A:** `10a.health_vs_healthcare_disparity`*

The comparison is by shared words, so a card that says the same thing in quite different words can have been missed. These pairs were read and left, because the card states a general fact that the question applies: `2a.fluidity_buffer`, `5e.why_heat_speeds_reactions`, `1d.atp_per_fadh2` and `1d.succinate_electron_path`.

## The first cards in 1A and 1D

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

### Blind check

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

### Second-model review

A different model reviewed all 286 cards and reported 45 findings on 44 cards. The agent applying them checked each factual one against the library or a second source. None was rejected outright, but most were applied in simpler words than the reviewer suggested.

- **Wrong or misleading facts.** 28 findings changed what a card says, asks or accepts. Eight of those cards are core.
- **Accepted answers.** 17 findings added missing forms. All 148 typed cards were then checked for the same gaps, such as combined names, spaces for hyphens, superscripts and units. "C ascorbate" and its variants were left out as unnatural.
- **Answers no longer accepted.** Chaperonin, "feedback" on its own and the carnitine shuttle, from the findings. The wider check also removed polyubiquitin (`1a.degradation_tag`) and hepatocytes (`1d.ketone_making_organ`), which name something other than what is asked.
- **Glucagon and fat.** `1d.glucagon_actions` and `1d.glycerol_fate` no longer say glucagon drives fat breakdown. The textbook says it does, but its role in people is disputed, so the cards say nothing either way.
- **Overlap.** `1d.cycle_rate_limiting_enzyme` (core) now asks for the enzymes that both release CO₂ and control the cycle. `1d.co2_releasing_steps` (not core) had the same answer, so it was removed.

The reviewer's own sources were mostly journal articles, which were not opened. The changes rest on the library, Wikipedia, one LibreTexts page and one NIDDK page, all read. Some changed cards therefore lean on Wikipedia.

### What was checked

- **Quotes.** Every card has at least one exact quote from an OpenStax section in the private library, 681 in all. `fixtures/check_evidence.py` confirms each quote is really there. It can't tell whether the card reads the quote correctly.
- **Claims.** The writer compared each card's prompt, answer and explanation with its quotes.
- **Section choice.** Every quote comes from a section assigned to 1A or 1D, except one for `1d.high_energy_bond_misconception` from Organic Chemistry 1.4. For 33 cards, none comes from the card's own topic; the support is in a neighboring topic's section.
- **Copying.** No tracked text shares eight or more words in a row with the library.

Not checked:

- 140 cards have a Wikipedia or LibreTexts page as a second source. Only the ones the fixes rely on were opened.
- The 15 drawing descriptions were not re-sourced. Some ask for things that no card covers now, such as double-reciprocal plots and gels with a reducing agent.

### Gaps to fill

The assigned OpenStax sections don't cover these, so their cards were removed. Some have since come back as [gap cards](#gap-cards) and are off this list. Don't reuse the IDs for other facts; restore a card under its old ID once a trusted source supports it.

Four may only need a wider topic map, because OpenStax sections assigned to other categories appear to support them: `1a.trypsin_specificity`, `1d.one_center_difference`, `1d.free_fatty_acid_carrier` and `1d.respiratory_quotient_fat`.

| Topic | Missing |
|---|---|
| Enzyme inhibition | Transition state analogs |
| Ligand binding and cooperativity | Kd, Hill coefficient, T and R states |
| Protein electrophoresis | Native gels, isoelectric focusing |
| Protein structure | Cystine, disulfide location, domains, turns, collagen's triple helix, amyloid, trypsin's cutting sites |
| Other enzymes and motors | Kinesin and dynein, translocases, apoenzyme and holoenzyme |
| ATP yield | ATP per acetyl-CoA and palmitate; protons pumped and used |
| Sugars | The words epimer and dihydroxyacetone as the simplest ketose, and why glycogen's branches help |
| Glucose pathways | Fructose 2,6-bisphosphate control, AMPK, the cost and activation of gluconeogenesis, the two phases of the pentose phosphate pathway, entry of fructose and galactose |
| Glycogen | UDP-glucose, glycogenin, branching and debranching enzymes, control by calcium, AMP and glucose |
| Lipids | VLDL, hormone-sensitive lipase, albumin, carnitine transport control, activation cost, unsaturated fats, control of acetyl-CoA carboxylase |
| Amino acid breakdown | Glutamate dehydrogenase, ammonia transport |
| Mitochondria | ATP synthase parts, oligomycin, thermogenin, cytochrome c and caspases in apoptosis |
| Fuel use | Heart at rest, muscle by intensity, respiratory quotient, leptin resistance |

The blind check also found true cards that leave out something standard. Four have since been fixed. These remain:

| Card | Missing |
|---|---|
| `1d.why_atp_hydrolysis_favorable` | Resonance stabilization of phosphate |
| `1d.glycogen_building_enzyme` | UDP-glucose is the direct substrate |
| `1d.binding_change_mechanism` | Rotation also releases finished ATP |
| `1d.uncoupler_effect` | Oxygen use continues, and the energy becomes heat |

### Differs from the textbook

Here the card follows a second source or another OpenStax section, because the textbook passage is wrong, too broad or incomplete.

| Card | Textbook passage | Card |
|---|---|---|
| `1a.sigmoidal_curve` | Says the last of hemoglobin's four oxygens is harder to bind | Each oxygen bound makes the rest easier to bind |
| `1d.high_energy_bond_misconception` | Two Biology 2e pages (3.1 and 7.1) credit the energy to bonds breaking | Breaking a bond takes energy; the whole reaction releases it |
| `1a.noncompetitive_effect`, `1a.identify_noncompetitive` | Says the inhibitor keeps substrate from binding | It binds with or without substrate, and Km doesn't change |
| `1a.allosteric_shift` | Says activators strengthen substrate binding and inhibitors weaken it | Either can change binding, speed or both |
| `1d.pfk1_effectors` | One table lists AMP as both raising and lowering activity | AMP activates |
| `1a.kcat_name` | Gives one typical turnover number, and doesn't say the enzyme must be saturated | Values vary widely, and the prompt says saturated |
| `1a.class_lyase` | Uses an old name, dehydrases | Dehydratases |
| `1d.gluconeogenesis_precursors` | Says the starting materials all have three carbons | Some amino acids enter through the citric acid cycle |
| `1d.cellulose_indigestible` | Says human enzymes can't break beta(1->4) links | True of cellulose; lactase does cut the one in lactose |
| `1d.liver_vs_muscle_glycogen` | Biology 2e 37.3 has glucagon breaking down glycogen in muscle as well as liver | Glucagon acts on the liver, as Anatomy and Physiology 24.5 says |
| `1d.fat_cannot_become_glucose` | Doesn't mention that odd-chain fatty acids are an exception | Says most fatty acids, not all |
| `1a.competitive_effect` | Doesn't mention Km | Km rises |
| `1a.inactive_precursor_name` | Uses only "proenzyme" | "Zymogen", with "proenzyme" also accepted |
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

### Where sources disagree

- **ATP per glucose.** The textbook gives 36, using 3 ATP per NADH and 2 per FADH₂. Many current sources give 30 to 32. The cards use 2.5 per NADH, 1.5 per FADH₂ and 30 to 32 per glucose.
- **Cofactor.** One OpenStax book uses it for metal ions only, and another includes coenzymes. `1a.cofactor_terms` says so.
- **Enzyme classes.** The textbook lists six. The current list has a seventh, translocases.

### Look at these first

- Every card under "Differs from the textbook", especially `1a.allosteric_shift`, which changed after the blind check and again after the second-model review.
- Every other card changed after the second-model review, since none has been rechecked.
- `1d.palmitate_rounds`, `1d.glucose_c4_epimer` and `1d.tenfold_k_energy`: worked out from the passage, which doesn't state the answer in those words.
- `1d.nad_transfer_ion`: rests on a passing comparison in the text.
- `1d.hunger_hormone`: rests partly on a garbled table row.
- `1d.rate_controlling_features` and `1d.nonpumping_complex`: these now ask something different from what their IDs suggest.

## Cells and molecules: 1B, 1C, 2A, 2B and 2C

Status: **pending human review**. This section also covers nine new cards in 1A and 1D.

Every topic in the five categories has at least one core card. Every new card has at least one exact quote from the library. For the cards under "Filled from outside the library", that quote covers only part of the fact, or only the background.

### Differs from the textbook

| Card | Textbook passage | Card |
|---|---|---|
| `1d.atp_per_nadh`, `1d.atp_per_fadh2`, `1d.glucose_atp_range` | Uses 3, 2 and 36 | Uses 2.5, 1.5 and 30 to 32 |
| `2a.receptor_uptake_coat` | Also gives clathrin a role in phagocytosis | Names clathrin only for receptor-mediated uptake |
| `2a.cilium_motor` | Calls the central pair of a cilium a doublet | Two single microtubules |
| `2a.resting_potential_ion` | Credits the resting potential mainly to the pump | K+ leaking out sets it, and the pump keeps up the gradient |
| `2a.three_filaments` | One page describes intermediate filaments as keratin only | Keratin is one of several |
| `2c.totipotent_vs_pluripotent` | One page calls the inner cell mass totipotent | Pluripotent, as another page of the same book implies |
| `2c.oocyte_pauses` | Biology 2e 43.5 has the egg finish meiosis before fertilization | It finishes only if fertilized, as Anatomy and Physiology 28.1 says |
| `1c.two_gene_cross_ratio` | Says every allele combination is equally likely | States that the genes are unlinked and control separate traits |

### Filled from outside the library

Each fact has two public sources unless the table says otherwise.

| Topic | Cards |
|---|---|
| Enzyme kinetics | `1a.km_name`, `1a.vmax_name`, `1a.doubling_enzyme` |
| Enzyme inhibition | `1a.uncompetitive_effect`, `1a.mixed_effect`, `1a.irreversible_inhibition` |
| ATP yield | `1d.atp_per_nadh`, `1d.atp_per_fadh2`, `1d.glucose_atp_range` |
| Genetics | `1b.wobble_position`, `1b.gc_content_and_melting`, `1b.amino_acid_swap_mutation`, `1c.penetrance_vs_expressivity`, `1c.inborn_error_of_metabolism`, `1c.mutagen_vs_carcinogen`, `1c.molecular_clock_idea` |
| Bacteria | `2b.growth_curve_phases`, `2b.oxygen_needs`, `2b.jumping_genes` |
| Development | `2c.neighbor_directs_fate` (a university glossary), `2c.determined_vs_differentiated` (a college course page) |

These rest mainly on the library and use one or two Wikipedia pages, or one other page, for a detail: `1b.overwinding_relief`, `1b.early_stop_mutation`, `2a.resting_potential_ion`, `2a.cilium_motor`, `2b.bacterial_wall_material`, `2b.gram_positive_vs_negative`, `2b.doubling_time_count`, `2c.oocyte_pauses`, `2c.migrating_neural_cells`, `2c.notochord_role`, `2c.totipotent_vs_pluripotent`, `2c.apoptosis_vs_necrosis` and `2c.permanent_division_stop`.

`1a.km_name`, `1a.doubling_enzyme`, `1a.uncompetitive_effect`, `1a.mixed_effect`, `1a.irreversible_inhibition`, `1d.atp_per_nadh` and `1d.atp_per_fadh2` bring back removed cards under their old IDs, reworded.

### Still missing

- 1A: transition state analogs.
- 1D: ATP per acetyl-CoA and per palmitate.
- 1B: gene amplification. 2C: regeneration.
- Some details in explanations come from general knowledge, not from a quote. Examples are the names of diseases and drugs.

### Look at these first

- `1c.penetrance_vs_expressivity`: the library supports only part of it.
- `1a.mixed_effect`: only one source says in words which way Km moves. The other gives the equation.
- `2a.osmotic_pressure_of_salt`: worked out from the definition.
- `2b.prokaryote_vs_eukaryote`: says "typical", because some bacteria break the pattern.

## Body systems and mind: 3A, 3B, 6A, 6B, 6C

Status: **pending human review**.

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

"Checked" means the writer opened a second source. The others rest on general knowledge or on another OpenStax passage, so read them with care.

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
- `6b.fluid_vs_crystallized`: when fluid ability starts to decline depends on the test and the study, so the card says "on average".
- `6b.depressant_transmitter`: alcohol also acts on other receptors.
- `6c.fast_and_slow_stress`: "within seconds" is general knowledge, not a quoted claim.
- `3b.heart_cell_junctions` and `3a.electrical_synapse_channels`: different questions with the same answer.

Not covered: Broca's and Wernicke's areas have no card here, because they fit the behavior categories better.

## Physics and general chemistry: 4A to 4E and 5A

Status: **pending human review**.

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
| `4d.alcohol_ir_band` | Organic Chemistry 12.7 ends the carboxylic acid O-H band at 3100 cm⁻¹ | 2500 to 3300 cm⁻¹, as section 20.8 of the same book says |
| `4d.absorbed_vs_seen_color` | One passage's colors don't match its own figure | States the complementary color rule and gives one example |
| 4D conventions | Pages give different limits for visible light | About 400 to 700 nm |

### Look at these first

- `4c.electrode_signs` and `4c.electron_flow_direction`: core cards whose main fact comes from outside the library.
- `4c.right_hand_rule_direction`: depends on picturing the page. A drawing would be better.
- `4d.alcohol_ir_band`: accepts both "hydroxyl" and "alcohol".
- `5a.strong_acids_list`: some lists have seven. The explanation mentions chloric acid.
- `5a.ksp_from_solubility`: a typed formula, which can be written in many ways.

## Core cards for 5B, 5C, 5D and 5E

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
| `5d.strecker_carbon_source` | Master Organic Chemistry and Wikipedia name cyanide. |
| `5d.kinetic_enolate` | Soderberg (LibreTexts), Wikipedia |
| `5d.beta_lactam_reactivity` | OpenStax's own feature on LibreTexts, left out of the library, and Wikipedia |

Outside sources also support PCC in `5d.mild_oxidation_product`, vacuum distillation, and part of the extraction and Gabriel cards.

### Differs from the textbook

| Card | Textbook passage | Card |
|---|---|---|
| `5b.hydrogen_bond_donor_atoms` | Organic Chemistry 2.12 names only oxygen and nitrogen | Adds fluorine, as Chemistry 10.1 does |
| `5e.first_law_equation` | The physics book has W as work done by the system; the chemistry book has w as work done on it | Uses the physics form and explains the other |
| `5d.acids_that_decarboxylate` | Says losing CO₂ is unique to acids with a second carbonyl | Says only that such acids lose it easily |
| `5d.sn1_intermediate` | First describes the product as a 50:50 mixture, then says most reactions give a small excess of inversion | Says mostly racemic |
| `5d.mild_oxidation_product` | Uses Dess-Martin periodinane and says chromium reagents are now rare | Also names PCC, which is still common in courses |

### Gaps

- **5D:** lactones and lactams beyond the one penicillin card. Grignard reagents have no card of their own.
- **5E:** thermal expansion, the third law and the critical point have no card. The library covers them; they were left out to keep the set small.

### Look at these first

- `5c.when_fractional`: thin sourcing, described above.
- `5b.force_strength_order`: true for molecules of similar size only.
- `5e.order_from_doubling` and `5e.reverse_barrier`: worked out from the passage, which doesn't give these numbers.
- `5d.favored_tautomer` and `5c.distillation_property`: accept "ketone", and "vapor pressure" or "volatility". Check that these are fair.

## Behavior and society cards (7A to 10A)

Status: **pending human review**.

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
| `7a.broca_vs_wernicke` | Says speech stays sensible after damage to Wernicke's area | Speech flows but often lacks meaning |
| `7b.asch_dissenter` | Says conformity nearly disappears with one dissenter | It fell sharply |
| `7a.ptsd_group` | Says symptoms last at least a month | More than a month, as the DSM-5 says |
| `9b.demographic_transition` | Says birth rates are higher in the second stage | Births stay high while deaths fall |
| `10a.absolute_vs_relative_poverty` | One section defines relative poverty by median income and links it to the official U.S. poverty line, which is a fixed amount for each household size | Uses the other section's definition, the usual standard of living |

### Gaps

- Kelley's covariation model of attribution: no second independent source was found.
- Stem cell treatment for damaged neurons: no card.

### Look at these first

- `7a.incentive_theory`, `7b.taboo` and `8c.game_theory`: the outside sources agree on the idea but don't word it as the card does.
- `7c.escape_vs_avoidance` and `8c.role_exit`: rest on outside sources.
- `8b.stereotype_threat` and `8b.actor_observer`: the exam teaches both, but later studies don't always find the effect. The explanations say so.
- `9b.demographic_transition`: departs from the textbook.
- `9b.racialization`: definitions vary between authors.
- `10a.social_exclusion`: accepts "marginalization", which some authors keep separate.

## Gap cards

Status: **pending human review.** Both [independent checks](#checks-of-the-gap-cards) are done. These 60 cards fill gaps the earlier checks reported, plus others found by comparing every card with the syllabus. By category: 1A 10, 1B 2, 1C 1, 1D 2, 2A 2, 2B 1, 2C 1, 3A 1, 3B 6, 4A 1, 4C 1, 4D 2, 4E 5, 5A 2, 5C 4, 5D 6, 5E 6, 6A 2, 6B 3, 7A 1, 7C 1. Thirty are typed and 13 are core.

`4e.limiting_reactant_name` and `4e.percent_yield_calc` already covered part of the reported yield gap. `4e.theoretical_yield_calc` adds the calculation from two given amounts. Nine IDs return from the removed list with the same fact: `1a.michaelis_menten_equation`, `1a.rate_at_three_km`, `1a.lineweaver_burk_intercepts`, `1a.catalytic_efficiency_ratio`, `1a.sds_page_principle`, `1a.hydrophobic_effect` and `1a.proline_breaks_helices`, along with `1a.phosphorylated_residues` and `1d.ldl_vs_hdl`.

### Checks of the gap cards

A separate Claude agent answered all 60 prompts without the answers, and so did a second model. Both agreed with every answer. The first asked for six fixes and the second for seven, four of them about the same cards. The second model then answered the eight changed cards again without the answers and agreed with all of them. Its one finding made the `3b.pepsinogen_cells` prompt ask for the main source.

| Card | Change |
|---|---|
| `5e.arrhenius_equation` | The prompt now asks what activation energy and temperature each do, since raising A also raises k |
| `1c.testis_gene` | The explanation now speaks of XX embryos. An XY embryo without a working SRY gene usually gets streak gonads, not ovaries. Also accepts "testis-determining factor" and "TDF" |
| `2c.implantation_site` | No longer accepts "uterus", which is the whole organ |
| `3a.milk_making_hormone` | Oxytocin acts on cells around the milk-making sacs, not mainly on the ducts |
| `3b.pepsinogen_cells` | Also accepts "chief" |
| `4e.particles_per_mole` | Also accepts the number followed by "molecules" |
| `6a.two_eye_depth_cue` | Disparity depends on distance from the point you look at. "Nearer objects give a bigger difference" was wrong |
| `3b.b_cell_maturation_site` | The prompt now asks about development up to immature B cells, because they finish maturing elsewhere, mainly in the spleen |

One finding was not applied: listing plurals such as "disulfide bonds" for `1a.reducing_agent_target`. The app already accepts them.

### Filled from outside the library

The library gives only background for these. Each main fact rests on two outside sources that agree.

| Card | Sources |
|---|---|
| `1a.michaelis_menten_equation`, `1a.rate_at_three_km` | LibreTexts 6.3, Wikipedia |
| `1a.lineweaver_burk_intercepts` | LibreTexts 6.3, Wikipedia |
| `1a.lineweaver_burk_shared_y` | LibreTexts 6.4, Wikipedia |
| `1a.catalytic_efficiency_ratio` | University of Washington, LibreTexts 6.3 |
| `1a.sds_page_principle` | LibreTexts 3.3, Wikipedia |
| `1a.reducing_agent_target` | LibreTexts 3.3, Wikipedia |
| `1a.hydrophobic_effect` | LibreTexts 4.9, Wikipedia |
| `1a.proline_breaks_helices` | LibreTexts 4.2, Wikipedia; the library gives the ring |
| `1d.ldl_vs_hdl` | LibreTexts Science of Nutrition 6.2, Wikipedia |
| `1d.ketogenic_only_amino_acids` | LibreTexts 18.5, Wikipedia |
| `5c.protein_absorbance_280`, `5c.bradford_assay` | Rice University, Wikipedia |
| `5c.specific_activity`, `5c.salting_out` | LibreTexts 3.3, Wikipedia |

`5d.vision_vitamin`, `5d.membrane_antioxidant_vitamin` and `6b.representativeness_example` rest on the library, with one outside source for a detail. So does `1c.testis_gene`, for the gene's other name. `6a.two_eye_depth_cue` and `3b.b_cell_maturation_site` each take a detail from two.

### Differs from the textbook

- `5d.calcium_absorption_vitamin`: the book says calcium can't be absorbed without vitamin D. Some is absorbed anyway, so the card says "well".
- `2a.osmotic_pressure_equation`: the book's equation has no factor for ions. The card includes i and says many books leave it out.
- `3b.b_cell_maturation_site`: the book has mature B cells leaving the bone marrow. The two outside sources say immature ones leave and finish maturing in the spleen.
- `1c.testis_gene`: the book says anyone without a working SRY gene will be female. The card says only what usually happens in XX embryos.

### Core swaps

Ten older cards left the core to make room, which brings it to 786. They stay in the deck.

| New core card | Left the core | Core card that still covers the idea |
|---|---|---|
| `1a.lineweaver_burk_intercepts` | `1a.tightest_bound_state` | `1a.enzyme_lowers`, `1a.catalytic_strategies` |
| `1a.hydrophobic_effect` | `1a.class_lyase` | None; three other enzyme classes were already outside |
| `2a.particle_count_properties` | `2a.hollow_tube_protein` | `2a.three_filaments` |
| `3b.fsh_roles` | `3b.heart_cell_junctions` | `2a.junction_jobs` |
| `4c.ohms_law_calc` | `4c.recharging_cell_type` | `4c.nonspontaneous_cell` |
| `4d.snells_law` | `4d.sound_wave_type` | `4a.transverse_vs_longitudinal` |
| `4e.pauli_exclusion` | `4e.isotope_name` | None |
| `5a.water_ion_product` | `5a.phosphate_formula` | None |
| `6b.representativeness_example` | `6b.smallest_meaning_unit` | None |
| `7c.discrimination` | `7c.instinctive_drift` | None |

`1a.mixed_effect`, `1a.achiral_amino_acid` and `7a.overjustification` were considered and stay in the core. The last is the only core card on motivation.

Two more topics now have no core card of their own: `batteries` (4C) and `sound` (4D). The table names the cards that cover them.

The ten cards are marked `was_core`. A student who has already started one keeps getting it on the same schedule, until they choose "I know this already". It no longer counts as a core card. One they never started is like any other card outside the core.

### Gaps left open

- **No second source opened, or none found:** Kd, how a bacterial flagellum turns, Kelley's covariation model.
- **Beyond the depth needed:** transition state analogs, kinesin and dynein, cytochrome c in apoptosis, ATP per palmitate, gene amplification, disproportionation, thermal expansion, the critical point, the third law, source monitoring, spreading activation, crude birth rate.
- **Useful, but outside the limit of about 60:** isoelectric focusing, origins of replication, inbreeding, growth hormone, isoprene units, mean arterial pressure, T-tubules, lung volumes, vitamin B12 absorption, the large intestine, Q = CV, lead-acid batteries, dispersion and lens aberration, electron affinity, lactones and lactams, state functions, conduction and convection, feature detection, the cocktail party effect, the reward pathway, Korsakoff syndrome, narcolepsy and sleep apnea, linguistic determinism, belief perseverance, achieved status, culture and attribution.

### Look at these first

- `4e.theoretical_yield_calc`, `4c.ohms_law_calc`, `5e.engine_efficiency_calc`, `5e.carnot_limit_calc`, `4a.work_from_power`, `1a.rate_at_three_km`: the numbers are the writer's own.
- `6a.two_eye_depth_cue`: accepts both "retinal disparity" and "binocular disparity".
- `1a.hydrophobic_effect`: true near room temperature, as the card says.

## Human review

| Reviewer | Date | Cards | Result |
|---|---|---|---|
| | | | |
