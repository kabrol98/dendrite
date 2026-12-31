# Design

**Garden is the approved visual design.** Start with [garden/START-HERE.md](garden/START-HERE.md). Build it natively in SwiftUI once the owner assigns the UI phase. The packet is kept as delivered; corrections and open questions go here.

## Correct before use

**All five amino acid drawings have the wrong stereochemistry.** They show NH₃⁺ on a wedge, H on a hash, COO⁻ at upper left and the side chain at upper right. That reads as the D form (R); the deck and proteins use L (S). RDKit also calls the wedge-opposite-hash pattern ambiguous and ignores it. With H left out, it reads all five as R. The atoms, bonds and charges match the deck.

When drawing natively, keep the layout, put NH₃⁺ on a hash and leave out H. Check every structure against the deck's SMILES. `garden/assets/` and `Garden.html` both have the error, so do not ship or trace them unchanged.

## Settle when planning the UI

- **Self-rated recall.** Garden's Structure and Code exercises are self-rated after a reveal, and the ring counts "Got it". The core package schedules only graded attempts, treats a reveal as a miss, and has a self-grade only for drawings, which is never scheduled. Either type the answers, which fits the package as it is, or add a separate self-rated result.
- **Structure cards.** The deck has code cards only. Structure needs its own cards, and 15 more drawings to cover all 20 amino acids.
- **Storage.** There are no tables yet for preferences, drafts or lesson sessions.
- **App target.** The packet says to reuse the existing target in `ios/`, which was built as a disposable test app. Settle its name and bundle ID before the first TestFlight upload.

## Original mockup brief

Kept for the states it lists. Garden wins where they differ. Prototype landscape split view and portrait single-column on iPad. Use the synthetic session. No dependency on a live provider.

1. Today — immediate “I just studied…” entry, editable exam date, recent topic, suggested connection with reason and quick recall.
2. Tutor — nickname and style controls, text explanation, embedded native MCQ, follow-up, Pencil scratchpad and explicit selection before sharing ink.
3. Recall — choose duration, text or drawing prompt, reveal, self-grade and retry. Make offline availability visible.
4. Progress — show a milestone and its evidence. Let her inspect and correct a mistaken exposure.

Include empty history, offline, quota reached, unclear screenshot and resumed session. Support Dynamic Type, VoiceOver, touch without Pencil and reduced motion. Preserve focus during streaming. Keep answer state when rotating.

Blueprint screenshots pending. Use redacted local copies only, outside Git. Inspect dashboard, schedule, lesson, question explanation and exam report. Derive synthetic fixtures. Validate proposed OCR mappings with the student before recording exposure. Do not assume screen layout or automatic account access.
