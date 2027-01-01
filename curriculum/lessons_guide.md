# Guided lessons

One JSON file per broad topic in [`lessons/`](lessons), such as `fluids.json`. Put nothing else in the folder. All 139 broad topics have one.

A lesson is for someone who has watched the course video on a topic and is still shaky. It doesn't replace the video. It takes 5 to 10 minutes, clears up one common mix-up, and hands over to fact cards and the question bank.

[`GuidedLessons.swift`](../Packages/DendriteCore/Sources/DendriteCore/GuidedLessons.swift) loads them, and [the app shows them](../docs/learning.md#guided-lessons) on each topic's pages in Tutor and Recall. Gene regulation also has two older lessons, which are written in Swift and have their own chat.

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
- Add a picture only if it would replace words, and make sure the step works without it.
- A picture sits above the question, so it must not show the answer, or a step of the reasoning that the text leaves to the student. Use another example, or set `after_answer`. Check it against the later questions and the bank as well.
- Explain every term before a reply or the summary uses it. Give the student numbers worked through before the hardest calculation.
- Teach the facts that decide between the options. If the summary says “ask whether the reagent is a base”, a step has to say which ones are.
- Describe what usually happens as usual. Watch for “only”, “never”, “always” and “the problem goes away”.
- Keep a simple model simple, and make it exact in one place. State what is held fixed in the question's own situation, or once in `conventions`. Don't hedge the teaching.

### Questions

- The student should have to use the idea. If they can answer by finding a sentence in the text above, ask something else.
- Each wrong option is what someone with a particular misunderstanding would choose. In a calculation, it is the result of one particular slip.
- **Hint:** say where to look or what to do first. Don't narrow it to one option.
- **Reply to a wrong option:** start with “Not quite.” Name the thinking behind it, say what is right in it, and end with something to try. Don't give the answer, because the student can try again. If the options pair two choices, don't confirm the right half, because that leaves one option.
- **Reply to the right option:** start with “Yes.” Say why it is right, and add one thing worth keeping.
- Put every condition that the answer depends on in the question: what stays fixed, what is mixed in, what counts as normal. Numbers in a table have to be possible together.
- The data step has to need the data. Don't state the result in the text or the title above it.
- A hint must not repeat the shape of the right option, or point to the only option of its kind, such as the only action.
- A wrong reply must be true of the whole option. Don't call one half right if only one other option shares that half, and don't print a sum that contains the answer.
- A reply can't rely on something the story doesn't say. If it says a behavior grows, the story has to show it growing.
- Vary the right answer's idea as well as its letter. If one type is right again and again, the student learns to pick it.
- Keep options alike in length and shape. Name options by their content, never by letter.
- At least one step is a worked example, and at least one gives a small experiment, a table or a scenario to read.
- Transfer questions use a situation that the lesson hasn't mentioned.

### Stay clear of the question bank

The bank is where the student finds out what they can do, so a lesson must not use up its questions. Read all of the topic's bank questions first. Don't reuse a situation, a set of numbers or a twist, and don't use a bank question's answer as an example. Check the replies and the summary too: a reply can state a bank answer, and a summary line can hand over the shortcut that solves one. Look beyond the topic's own questions, because a neighbor topic may ask the same thing.

The same goes for books. A famous textbook example, such as a child who screams for candy, needs a story of our own.

`check_lessons.py --closest` shows the bank question most like each lesson question. It compares words only. Two questions can ask the same thing in different words, so compare them yourself as well.

## Format

`excretory_system.json` and `enzymes.json` are good examples. Every field is required unless the table says otherwise, and no others are allowed.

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
| `next_cards` | 3 to 8 card IDs from the topic or its narrower topics, in the order to do them. If there are fewer than 3, list them all. |

A step has:

| Field | Rule |
|---|---|
| `kind` | `concept`, `worked_example` or `data` |
| `title` | The idea in a few words |
| `teach` | Short paragraphs, at most 110 words together |
| `worked_example` | Only in a `worked_example` step. One line of the example in each string. |
| `picture` | Optional. `name` starts with the topic and is an image in the app. `alt` says what it shows for someone who can't see it, in at most 65 words, and follows the same rules as the picture. `after_answer` is `true` if it may appear only after the answer. |
| `claims` | The claims that the text and the question rest on |
| `question` | As below |

A question has:

| Field | Rule |
|---|---|
| `id` | `lesson.<topic>.<name>`. Never reuse one. |
| `scenario`, `table` | Optional, and a `data` step needs one of them. A table has `columns` and `rows`, all text. |
| `prompt`, `options`, `key`, `hint` | As in the [question bank](questions.md), with options `a` to `d` |
| `replies` | One for each option |

### Pictures

[`make_pictures.py`](make_pictures.py) draws every picture, in a light and a dark version, into `Lessons` in the app's asset catalog. Each picture is one short function there. Edit it, run the script, then look at both versions at 340 and 500 points wide. Never edit an SVG by hand. The checker refuses a picture that no lesson uses, a name that nobody has drawn, and a file that doesn't match the script.

Text is at least 15 points on the 500-point canvas. Use one accent color and never tell things apart by color alone. The letters are outlines from the Inter font, in `picture_glyphs.json`, so that they look the same everywhere. Its license, the SIL Open Font License, is named in the file.

### Limits

The checker also limits the length of every text, spreads the right answers over the letters, and stops the right answer from usually being the longest.

### Answers and topic strengths

Each question becomes an `ObjectiveItem`, and every answer is saved as an `Attempt` under the lesson's topic. Only the transfer questions count toward the topic's strength, under the existing rules: without help, and the first time that day. A step asks about what it has just taught, so a right answer there shows that the text was read, not that the topic is known.

The loader marks each question with `countsTowardStrength`. A step's item has the skill `guided_step`, which is stored with the attempt, and `TopicStrengths` leaves those attempts out. They still make the topic covered. The writer sets nothing: a question's place in the file decides.

### Changing a lesson that has shipped

A stored answer holds only the question's ID and the option's letter. Fix wording freely. If you change what a question asks, what an option means or which option is right, give the question a new ID. Nothing checks this yet. A lesson that she has open goes on at the first question without an answer if the one she was on is gone.

## Evidence

Record the passage you read for every claim in a private evidence file. Never commit it, and never put a quote from the library in a tracked file. `check_evidence.py` checks the quotes for claims that cite OpenStax. For the other sites, open the page, and record its address, a short quote and the date. Don't download NCBI pages with a script.

## Commands

```sh
python3 curriculum/make_pictures.py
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
- [ ] No picture, alt text, hint or wrong reply gives the answer away. Each wrong reply fits the thinking behind that option.
- [ ] The transfer questions are new situations.
- [ ] No question asks the same thing as a bank question, whatever the words.
- [ ] The cards fit the lesson.
- [ ] Nothing is copied from a book, a course or a test.

All 139 lessons were written on 2026-12-31 and are source-checked. Two models answered every question blind and checked each lesson. After the corrections, one of them answered every changed question blind again. That last check asked for small wording changes, which are in.

The answer order was then randomized once. In the first drafts, the first four right answers usually used each letter once, so the fourth could be guessed.
