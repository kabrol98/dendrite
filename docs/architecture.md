# Local architecture

One iPad, one student. SwiftUI owns presentation. Use Swift concurrency and URLSession. Proposed storage is GRDB/SQLite for explicit migrations, Keychain for credentials and protected app files for ink. Verify deployment target on the student's iPad. Keep domain logic portable to macOS. No sync or operator backend.

UI → session coordinator → local history and context selector → provider protocol → streamed events → validated native views. Inject a mock implementation. Separate credential lifecycle from generation. Store completed events transactionally with stable IDs. Never evaluate generated code. Limit first response types to text, question, hint and summary. Validate option IDs and render safe text on malformed output. Grade objective items locally against reviewed keys.

Initial tables: preferences, topics, edges, study_events, sessions, messages, attempts, review_cards, reviews, milestones, assessments. Version each schema. Preserve attempts through upgrades. Keep topic mappings editable. Persist dates as UTC instants with local day context.

Use Vision locally for course progress screenshots if feasible. Preview extracted titles for confirmation. Discard originals by default. Only send selected content to OpenAI after clear disclosure. Ink stays on the iPad, except a drawing the student asks ChatGPT to check: that sends its picture, what the card asked and Dendrite's own answer. Keep chat and recall local between requests. No permanent document library. Exclude credentials from exports, crash logs and diagnostics. Provide local deletion and explicit data export. Test schema validation and rollback on failed restore. Warn that exported study records are private. Progress is shared only by the student's own tap, through the iPad's share sheet, from an explicit list of fields: see [Sharing progress](../ios/README.md#sharing-progress).

Working on a gap is a fixed sequence in `GapSession`. The model fills in one step at a time against a strict schema, and the app validates it, grades and decides what comes next. The start page shows the exact request before the first one is sent. What every tutor request may say about the student is one value, `TutorMemory`, behind one agreement, `TutorSharing`.

Offline, allow history, logging, scratch work and prepared recall. If quota runs out, preserve the draft and offer offline work. Never switch billing sources silently.
