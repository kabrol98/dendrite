# Design

**Garden is the approved visual design.** Start with [garden/START-HERE.md](garden/START-HERE.md). The [iPad app](../../ios/README.md) builds it natively in SwiftUI. The packet is kept as delivered; corrections and decisions go here.

## Corrected in the app

**All five amino acid drawings have the wrong stereochemistry.** They show NH₃⁺ on a wedge, H on a hash, COO⁻ at upper left and the side chain at upper right. That reads as the D form (R); the deck and proteins use L (S). RDKit also calls the wedge-opposite-hash pattern ambiguous and ignores it. With H left out, it reads all five as R. The atoms, bonds and charges match the deck.

The app draws all 20 from `curriculum/amino_acid_structures.json`, in the L form, with NH₃⁺ on a wedge and the side chain to the right. `curriculum/make_structures.py --check` compares each one with the deck. `garden/assets/` and `Garden.html` still have the error, so do not ship or trace them.

## Differences from Garden

- **Typed recall.** Garden's Structure and Code exercises are self-rated after a reveal. In the app the student types the answer and it is scored. Showing the answer counts as a miss. Draw stays self-rated.
- **All 20 amino acids.** Garden shows five; the app starts with those.
- **Send button.** It sits inside the text field, so the keyboard does not cover it.
- **Light appearance only**, as in Garden.

## Original mockup brief

Kept for the states it lists. Garden wins where they differ. Prototype landscape split view and portrait single-column on iPad. Use the synthetic session. No dependency on a live provider.

1. Today — immediate “I just studied…” entry, editable exam date, recent topic, suggested connection with reason and quick recall.
2. Tutor — nickname and style controls, text explanation, embedded native MCQ, follow-up, Pencil scratchpad and explicit selection before sharing ink.
3. Recall — choose duration, text or drawing prompt, reveal, self-grade and retry. Make offline availability visible.
4. Progress — show a milestone and its evidence. Let her inspect and correct a mistaken exposure.

Include empty history, offline, quota reached, unclear screenshot and resumed session. Support Dynamic Type, VoiceOver, touch without Pencil and reduced motion. Preserve focus during streaming. Keep answer state when rotating.

Blueprint screenshots pending. Use redacted local copies only, outside Git. Inspect dashboard, schedule, lesson, question explanation and exam report. Derive synthetic fixtures. Validate proposed OCR mappings with the student before recording exposure. Do not assume screen layout or automatic account access.
