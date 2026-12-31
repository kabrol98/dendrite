# Post-spike task • Garden

Start when the project owner assigns the UI phase. The existing spike instructions remain in effect until then. Record the spike outcome and any pending physical device checks separately. Mock-backed UI development can proceed once assigned even if live authentication remains unresolved.

1. Inspect current modules and tests. Reuse the existing session boundary. Keep diagnostic views reachable in development builds. Implement native SwiftUI views with shared tokens, previews and injected local sample data. Do not ship the HTML in a WebView.
2. Build Today → Tutor → follow-up with a synthetic prior session. Implement the lesson logger and profile sheet. Connect real inference only through the verified provider. Clearly identify demo-only content.
3. Build Recall and PencilKit self-check. Implement per-format state, review queue and local persistence. Derive the Today ring and Progress from the same observations.
4. Review with the student before expanding to all subjects. Capture the following results in the UI change description.

## Acceptance checklist

- [ ] Compare Today, Tutor, Recall and Progress at 1194 × 834, 834 × 1194 and narrow Split View. Attach screenshots and note deviations.
- [ ] Verify large Dynamic Type, VoiceOver navigation, touch targets, hardware keyboard and no overlap of lesson text with artwork.
- [ ] Log and remove prior topics. Check both grounded and no-history lesson openings.
- [ ] Attempt one question with a hint. Relaunch and resume. Confirm it is recorded as assisted.
- [ ] Test all five samples in each of three formats. Check the hidden answer, reveal, retry, round reset and milestone isolation.
- [ ] Compare each rendered molecule against its source at actual iPad size. Confirm no clipped atom labels or missing superscripts.
- [ ] On physical iPad sketch, rotate, reveal, compare and clear. Verify switching tabs retains the draft and no drawing leaves the device without consent.
- [ ] Simulate offline and quota errors. Verify offline practice and preserved drafts with no paid fallback.
- [ ] Report simulator, device, mock and live results separately. Keep unverified items explicit.
