---
name: live-llm-eval
description: Run and grade synthetic live-ChatGPT evaluations for Dendrite features (targeted tutor, drawing checks, question top-ups, or new LLM-powered study workflows). Use whenever testing prompts, comparing model tiers, or grading live OpenAI responses against synthetic student inputs.
---

Evaluate live ChatGPT behavior on synthetic MCAT study cases safely, reproducibly, and without risking real study data or runaway plan usage.

## Mandatory Safety Guards

1. **Explicit approval & credit check:** Confirm owner approval for live ChatGPT requests and verify paid extra credits are off on the test account before sending live traffic.
2. **Hard data isolation:** Assert in code that the eval uses a fresh temporary SQLite store path distinct from the real app store; abort immediately if paths match. Use only synthetic personas, synthetic mistakes, and computer-generated drawings—never real student history or personal identifiers.
3. **Kill switch:** Stop the entire batch immediately on the first rate-limit error, auth failure, unexpected model refusal, or device disconnect.
4. **Never ship eval harnesses:** Keep any temporary live-eval hooks local or behind `#if DEBUG` / the headless `DendriteEval` CLI—never push signing files or ship eval triggers in Release builds.

## Execution & Grading Workflow

1. **Prefer headless macOS eval first:** Use the `DendriteEval` CLI in `Packages/DendriteCore` (or offline fake-provider dry run first: `swift run DendriteEval --dry-run`) before touching a physical iPad. Only use the owner's dev iPad (`com.kabrol.dendrite.dev`) when testing iOS-specific device paths.
2. **Run a small canary before full scale:** Start with 10–20 synthetic cases and inspect every output before launching a 100+ case sweep.
3. **Compare model tiers quantitatively when latency/cost matters:**
   - Measure false-positive rate (wrong student answer/drawing marked right), false-negative rate (right marked wrong), refusal/parse-failure rate, and median latency across candidate models offered by the sign-in (never invent model IDs).
   - Example bar for drawing checks: `<5%` false positives and `<5%` false negatives on a balanced synthetic corpus (~200+ drawings).
4. **Blind independent grading:** Send saved transcripts to a separate model/subagent to grade for factual errors, agreeing with wrong student reasoning (e.g., sycophantic *"You're right that…"* openings before corrections), giveaway follow-ups, and app-side reply parser rejections.
5. **Re-run regression subset after prompt fixes:** Re-evaluate every conversation that had moderate/serious findings plus fresh cases, and report before/after tables.

## Completion Criterion

Return:
- Model(s) actually served by the provider, request count, latency, and any rate limits hit.
- Quantitative before/after scorecard (serious/moderate/minor findings or FP/FN rates).
- Clear distinction between synthetic/computer-made results and what still needs real human/Apple Pencil validation.
