---
name: content-verify-pipeline
description: Author, blind-check, recheck, balance, and proofread MCAT curriculum content (questions, fact cards, passages, guided lessons, equations, pathways) for Dendrite. Use whenever adding, revising, auditing, or verifying any file under `curriculum/` or running `fixtures/check_*.py`.
---

Produce source-grounded, dual-model blind-checked MCAT content without manual commander turn-by-turn shuttling or key-leak races.

Read [docs/content-standards.md](../../../docs/content-standards.md) for the exact item rules, safe-framing guidance, and schema expectations before authoring or reviewing.

## Pipeline Steps

Run every content batch through these stages in order—never skip blind stripping or deterministic validation:

1. **Ground & author:** Write original items strictly from local reference passages (`private/reference/`) or whitelisted sources (OpenStax, NCBI, AAMC). Record the supporting quote and verify every numerical calculation by script. Check existing items across *all* topics (not just the same subject) to prevent duplicates or cross-question giveaways.
2. **Validate structure & balance:** Run `python3 scripts/content_pipeline.py run-checks` (all `fixtures/check_*.py` validators in parallel) and `python3 scripts/content_pipeline.py check-balance <files>`. Fix any predictable answer-letter cycling (e.g., A/B/C/D repeating in order) via `check-balance --fix` before blind checking.
3. **Strip blind atomically (before launching checkers):** Run `python3 scripts/content_pipeline.py strip-blind <input> --output <blind.json> --manifest <manifest.json>` and confirm the blind file exists on disk *before* spawning any checker agent.
   - For **passages**, also generate a `--no-passage` blind file to verify questions actually require reading the passage rather than being answerable from textbook recall alone.
4. **Dual-model blind check in parallel:** Spawn two independent checkers (e.g., Claude Opus + Codex Astra) on the stripped blind file.
   - **Isolation boundary:** Give Codex only Dendrite's own stripped items (never textbook passages or private student notes).
   - Each checker solves every item without the key, then inspects the full item for factual errors, missing conditions, ambiguous distractors, famous-experiment look-alikes, and giveaway hints.
5. **Merge verdicts & revise:** Compare blind answers against the sealed manifest (`scripts/content_pipeline.py compare-blind`) and merge findings (`scripts/content_pipeline.py merge-verdicts`). Send one combined revision list to the batch writer. Drop items that cannot be fixed cleanly.
6. **Targeted blind recheck:** Run blind rechecks *only* on items whose stem, options, key, or passage changed.
7. **Combine & proofread:** Merge clean batches, run `python3 scripts/content_pipeline.py run-checks --self-test` plus `Packages/DendriteCore/test.sh`, and keep the "pending human review" label accurate in review sheets.

## Completion Criterion

A content batch is done only when:
- Both independent models agree on 100% of final answer keys (including rechecked edits).
- Passages pass the passage-dependence check.
- `scripts/content_pipeline.py run-checks --self-test` and `Packages/DendriteCore/test.sh` exit 0.
- No textbook text is copied verbatim and the content stays labeled "source-checked, pending human review".
