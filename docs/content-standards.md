# MCAT Content Standards

Single source of truth for authoring, verifying, and revising Dendrite's offline MCAT content (`curriculum/`). Use together with `.agents/skills/content-verify-pipeline` and `scripts/content_pipeline.py`.

## Core Principles

- **Ground truth first:** Author strictly from local reference passages (`private/reference/`) or whitelisted sources (OpenStax, NCBI, AAMC). Never copy textbook wording, worked examples, or famous named experiments that can be recognized without reasoning.
- **Honest labeling:** Every item stays labeled `"source-checked, pending human review"` until reviewed by a qualified person. Never call AI-checked content `"verified"`.
- **No spelling pedantry:** The real MCAT is multiple choice. Typed recall accepts harmless spelling typos (showing the right spelling) while rejecting ambiguous inputs or distinct scientific terms (e.g., `"lycine"` between lysine/glycine, or `"phosphodiester"` for `"phosphoester"`).
- **Non-commercial open-source posture:** Respect OpenStax non-commercial license terms. Do not waste agent cycles contacting third parties for permission on non-commercial open-source use; defer any commercial licensing decisions until after March 19, 2027.

## Item Quality Rules

1. **Self-contained stems:** Include every starting number, condition, and constraint inside the question itself—never rely on a neighboring worked example or unstated assumption (e.g., steady flow vs steady pressure, saturated solution).
2. **Zero giveaways:**
   - Hints and wrong-answer replies must not rule out all other options or hand away the key.
   - Check across *all* topics in `curriculum/` (not just the same subject) so a lesson or question never duplicates or gives away an answer to another item.
   - Balance option lengths so the correct answer does not stand out as consistently longest.
3. **Unpredictable answer-letter order:** Never cycle A, B, C, D in predictable sequences across a lesson or batch. Run `python3 scripts/content_pipeline.py check-balance <files>` (and `--fix` for non-ordered choices) before blind checking.
4. **Passage dependence (science passages):** Every passage set must be tested with `strip-blind --no-passage`. Questions must genuinely require reading the passage's data, experiment, or figures rather than being solvable from textbook recall alone.
5. **Formatting & symbols:** Use proper Unicode symbols (`CO₂`, `NAD⁺`, `→`, `−`, `°C`) and keep units/formulas on one line where appropriate; verify search still matches ASCII equivalents (`CO2`, `NAD+`).
6. **Math verification:** Independently recompute every numerical answer with a Python script before blind checking.

## Dual-Model Blind Verification

1. **Strip keys atomically first:** Run `scripts/content_pipeline.py strip-blind` and verify the blind file exists before spawning checkers. Never expose keys, explanations, hints, or writer doubts during the blind pass.
2. **Two distinct model families:** Run Claude and Codex (Astra) in parallel. Give Codex *only* Dendrite's stripped items—never textbook passages or private student info.
3. **Revisions & rechecks:** Merge findings via `scripts/content_pipeline.py merge-verdicts`, apply minimal clean fixes (dropping items that cannot be fixed cleanly), and blind-recheck every item whose stem, options, key, or passage changed.
4. **Biology safety-filter framing:** Some biology topics (pathogens, toxins, genetic engineering) can trigger strict model safety filters during passage generation. Frame MCAT biology passages around everyday physiology, metabolism, cell signaling, and standard genetics rather than toxin/pathogen scenarios; never bypass safety prompts automatically by changing lasting account settings.
