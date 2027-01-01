# Guided lessons

One JSON file per broad topic in [`lessons/`](lessons), such as `fluids.json`. Put nothing else in the folder. Five are written. The other 134 broad topics use the same format.

A lesson is for someone who has watched the course video on a topic and is still shaky. It doesn't replace the video. It takes 5 to 10 minutes, clears up one common mix-up, and hands over to fact cards and the question bank.

Lessons aren't in the app yet. [`GuidedLessons.swift`](../Packages/DendriteCore/Sources/DendriteCore/GuidedLessons.swift) loads them, but no screen shows them, and the Xcode project doesn't include the folder.

## Write one

1. **Find the mix-up.** Read the topic's cards and bank questions. Ask what someone gets wrong *after* the video. Choose one mix-up that the whole lesson can undo. If you can't name it in one line, choose a smaller one.
2. **Plan backward.** Write the transfer questions first. Then list the ideas they need, one per step, in the order they build on each other.
3. **Read the sources.** Open a passage for every claim before you write it. Use the claim only as far as the passage goes.
4. **Write the steps.** Teach one idea, then ask a question that uses it in a case the text didn't show.
5. **Check.** Run the commands below, work every calculation a second time, and read the lesson aloud.
6. **Hand over.** Someone who didn't write it answers every question without the keys. Only then does `content_status` change.

### Teaching

- Two short paragraphs are usually enough. Say why it happens, and use words the student already has. Explain a new term the first time it appears.
- Say what physically happens. “The kidney wants to save water” isn't a mechanism.
- A later step should need an earlier one. If two steps could swap places, ask whether both belong.
- Use our own wording and examples. Never copy or closely follow a book, a course or a test.
- Where books use a word differently, say which meaning you use, in `conventions`.
- Ask for a diagram only if it would replace words. Describe it in `diagram_wanted`, and make sure the step works without it.

### Questions

- The student should have to use the idea. If they can answer by finding a sentence in the text above, ask something else.
- Each wrong option is what someone with a particular misunderstanding would choose. In a calculation, it is the result of one particular slip.
- **Hint:** say where to look or what to do first. Don't narrow it to one option.
- **Reply to a wrong option:** start with “Not quite.” Name the thinking behind it, say what is right in it, and end with something to try. Don't give the answer, because the student can try again.
- **Reply to the right option:** start with “Yes.” Say why it is right, and add one thing worth keeping.
- Keep options alike in length and shape. Name options by their content, never by letter.
- At least one step is a worked example, and at least one gives a small experiment, a table or a scenario to read.
- Transfer questions use a situation that the lesson hasn't mentioned.

### Stay clear of the question bank

The bank is where the student finds out what they can do, so a lesson must not use up its questions. Read all of the topic's bank questions first. Don't reuse a situation, a set of numbers or a twist, and don't use a bank question's answer as an example.

`check_lessons.py --closest` shows the bank question most like each lesson question. It compares words only. Two questions can ask the same thing in different words, so compare them yourself as well.

## Format

The five lessons are the best examples. Every field is required unless the table says otherwise, and no others are allowed.

| Field | Rule |
|---|---|
| `schema_version` | `1` |
| `content_status` | `awaiting-blind-check` until someone else has answered every question without the keys and agreed. Then `source-checked`. The loader leaves out lessons that are still waiting. |
| `id` | `lesson.` and the topic |
| `category`, `topic` | A broad topic of that category in [`syllabus.json`](syllabus.json). The topic is also the file name. |
| `title`, `goal`, `mix_up` | What it is about, what the student will be able to do, and the mix-up it clears. One line each. |
| `minutes` | The checker's estimate, rounded: 200 words a minute, plus 25 seconds of thinking per question |
| `conventions` | Optional. What a word means here, where books differ, or what the lesson leaves out on purpose. |
| `sources` | `id`, `title` and `url`. Pages on openstax.org, ncbi.nlm.nih.gov, aamc.org, libretexts.org or wikipedia.org. |
| `claims` | `id` (`lesson.<topic>.claim.<name>`), `text` and `sources`. Each needs a page from one of the first three sites, or one from both LibreTexts and Wikipedia. |
| `steps` | 4 to 7, as below |
| `summary` | 3 to 6 lines |
| `transfer` | 2 or 3, each with `claims` and a `question` |
| `next_cards` | 3 to 8 card IDs from the topic or its narrower topics, in the order to do them |

A step has:

| Field | Rule |
|---|---|
| `kind` | `concept`, `worked_example` or `data` |
| `title` | The idea in a few words |
| `teach` | Short paragraphs, at most 110 words together |
| `worked_example` | Only in a `worked_example` step. One line of the example in each string. |
| `diagram_wanted` | Optional. A note for whoever draws it. The app doesn't read it. |
| `claims` | The claims that the text and the question rest on |
| `question` | As below |

A question has:

| Field | Rule |
|---|---|
| `id` | `lesson.<topic>.<name>`. Never reuse one. |
| `scenario`, `table` | Optional, and a `data` step needs one of them. A table has `columns` and `rows`, all text. |
| `prompt`, `options`, `key`, `hint` | As in the [question bank](questions.md), with options `a` to `d` |
| `replies` | One for each option |

The checker also limits the length of every text, spreads the right answers over the letters, and stops the right answer from usually being the longest.

### Answers and topic strengths

Each question becomes an `ObjectiveItem`, as in the two built-in lessons. An answer recorded under the lesson's topic counts toward that topic's strength under the existing rules: without help, and the first time that day.

### Changing a lesson that has shipped

A stored answer holds only the question's ID and the option's letter. Fix wording freely. If you change what a question asks, what an option means or which option is right, give the question a new ID. Nothing checks this yet, because no lesson has shipped.

## Evidence

Record the passage you read for every claim in a private evidence file. Never commit it, and never put a quote from the library in a tracked file. `check_evidence.py` checks the quotes for claims that cite OpenStax. For the other sites, open the page, and record its address, a short quote and the date. Don't download NCBI pages with a script.

## Commands

```sh
python3 fixtures/check_lessons.py
python3 fixtures/check_lessons.py --closest
python3 fixtures/check_lessons.py --self-test
python3 -I fixtures/check_evidence.py --library DIR --evidence FILE --items curriculum/lessons/fluids.json
Packages/DendriteCore/test.sh --filter GuidedLesson
```

## Review sheet

Copy this for each lesson. The reviewer didn't write it.

**Blind, without the keys, replies or hints**

- [ ] I read each step and answered its question. My answers match the keys.
- [ ] Each question has exactly one defensible answer.
- [ ] I worked every calculation myself.
- [ ] I couldn't guess the answer from an option's length or wording.

**Then, with everything open**

- [ ] The lesson clears up the mix-up it names.
- [ ] Each step teaches one idea, says why, and needs the steps before it.
- [ ] Every statement follows from a listed claim, and the cited page says so.
- [ ] No hint or wrong reply gives the answer away. Each wrong reply fits the thinking behind that option.
- [ ] The transfer questions are new situations.
- [ ] No question asks the same thing as a bank question, whatever the words.
- [ ] The cards fit the lesson.
- [ ] Nothing is copied from a book, a course or a test.

| Lesson | Written | Blind check | Status |
|---|---|---|---|
| `enzyme_control` | 2026-12-31 | Not done | Waiting |
| `aldehydes_and_ketones` | 2026-12-31 | Not done | Waiting |
| `fluids` | 2026-12-31 | Not done | Waiting |
| `excretory_system` | 2026-12-31 | Not done | Waiting |
| `associative_learning` | 2026-12-31 | Not done | Waiting |
