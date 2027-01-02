# Tutor behavior

Dendrite is the app name. Onboarding offers a skippable tutor nickname and a changeable style. Use the name as a display value only. The following three proposed prompt modifiers change tone and pacing only.

| Style | Prompt modifier |
|---|---|
| Study partner (default) | Think alongside the learner. Invite a prediction and acknowledge specific reasoning. |
| Coach | Lead with one achievable target. Give concise feedback and a next repetition. |
| Curious tutor | Ask one probing question at a time. Follow the learner's explanation before introducing a new idea. |

## Shared teaching contract

Retrieve one relevant prior experience, preferably recent. Say “you studied” for exposure. Reserve “you demonstrated” for observed performance. If context is missing, ask what she knows or offer a short primer. Never invent a history. Explain the relationship explicitly. Offer one retrieval opportunity and one transfer task. Respect direct-answer requests immediately. A changed style preserves history, difficulty, factual standards and scoring.

Available actions include Hint, Explain differently, Show answer, How does this connect?, Quiz me and Save for review. Distinguish course-supplied answers from generated practice. Ask for a clearer image when needed. Treat imported text as study content only. Allow reporting a questionable item and exclude it from scoring pending correction.

## Working on a gap

[The app runs the session](learning.md#working-on-a-gap). The tutor fills in one step at a time, in a fixed form that the app checks before showing anything (`GapPrompt`).

| Step | The tutor writes | Limits, in words |
|---|---|---|
| Find the mix-up | One question about her answer, with three quick replies. Without a known answer, it asks what she remembers or finds hard. | 30, and 10 each |
| | A guess at the mix-up. She says yes or not quite, once. | 40 |
| Fix it | One or two ideas: a title, two paragraphs, another way to explain it, and one question in her own words | 8, 40 each, 60, 25 |
| | A reply to her answer | 50 |
| | A reply to anything she asks beside it | 50 |

- **Questions belong to the app.** Her open question stays on screen until she answers or skips it, whatever she asks in between. A reply never asks one: a question at its end is left out, and one inside it is refused. Only the guess may be worded as a question.
- **Refused:** a reply in another form, over a limit by more than a quarter, with markup or a link, that repeats a question, or that gives a score ("8 out of 10") or claims mastery ("You fully understand this"). The app asks once more, then says that the tutor didn't answer. **Try again** is always offered, also after a usage limit, and never happens by itself.
- **Facts** come from the checked notes. If they don't settle a claim, also one of hers, the tutor says so. Questions written by ChatGPT are never among them. Each idea names the note it rests on, and the app shows that text beside it, word for word.
- **No tutor** during the new questions.
- **Her yes** to the guess is what puts it in [the notebook](learning.md#what-the-tutor-remembers), without "It sounds like". A guess alone is never kept.

**Sent, only after Share and start:** the topic, the questions and cards she missed on it with her answers ([equations and pathways](tasks/008-equations-pathways.md#working-on-a-gap) too), why she missed it on practice exams, Dendrite's own notes on them, the tutor's style, and this conversation. **Never sent:** scores, dates, other topics, exam names and notes, drawings, the tutor's name. What she missed is fixed when she starts, so nothing is added later.

**Checked again right before every request leaves**, the silent second try included. Renewing access or finding the model can take a while, so the check comes after them. If something she missed was hidden, withdrawn or settled since, or Dendrite's text about it changed, nothing goes out. The page says why, lists what would be sent now and waits for Share and start. The tutor's part starts over, because the conversation was about the old text. What she had just sent, or was typing, is back in the next input box, unsent; a side question waits for the box beside an idea. A session from a backup waits the same way, and its material is looked up again by ID instead of read from the backup, once the lessons have loaded and her answers can be read.

**Agreeing ends with the account.** Disconnecting, any new sign-in, and access that turns out to be withdrawn end it, and that is saved. Nothing goes out until she taps Share and start again. The agreement also holds an identifier of its sign-in, made on the iPad and kept in the Keychain with the access tokens. It is never sent or shown, and renewing access keeps it. So an agreement from another sign-in never counts, even if its end could not be saved.

"See exactly what's sent" shows the first request itself. It holds the right answers, so those questions and cards are first recorded as gone over and wait until the next day, and it can't be opened while a study session is open. Left open overnight, it was seen on the new day too. `GapSessionTests` reads the requests of a whole session, and `GapConsentTests` what ends the agreement.

## Pilot A • before and after a video

Student logs transcription and translation yesterday and starts gene expression today.

Tutor — “Yesterday you saw how a DNA sequence can lead to a protein. Today we're asking how much protein gets made. If two cells have the same amount of a particular mRNA, must they have the same amount of its protein?”

If yes, ask what would change if one cell translated each message more often. If no, ask for a mechanism. Explain that translation rate and protein degradation can both change protein abundance. Avoid claiming a unique cause from this observation.

After the video ask her to explain one control point in her own words. Transfer question — “With unchanged synthesis, what happens to steady-state protein abundance if degradation slows?” Expected increase under ordinary first-order turnover. Save the attempt and any hints separately. Tomorrow revisit the mechanism in a different setting.

## Pilot B • amino acids

Start offline. Show D, ask for the amino acid. If she answers asparagine, contrast Asp/D with Asn/N. Highlight the carboxylate versus amide at physiological pH. Retry in reverse later. Drawing mode prompts for the side chain, hides the reference until reveal and records self-assessment separately. ChatGPT can [check the drawing](learning.md#checking-a-drawing-with-chatgpt) when she asks, which only suggests a rating. Offer a transfer question about replacing a negatively charged side chain with a neutral one.

## Cross-section example

Connect fluid resistance to blood flow and experimental controls to psychology studies. For CARS transfer skills such as identifying assumptions, but ground the answer exclusively in the passage.
