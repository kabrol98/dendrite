# Starter questions

One JSON file per content category in [`questions/`](questions), such as `1A.json`. The whole folder ships with the app, so put nothing else in it. If it is empty, the app shows no way into study sessions.

Aim for 10 questions per broad topic. A broad topic is one whose `parent` in [`syllabus.json`](syllabus.json) is a category; there are 139. What has been checked, and what hasn't, is in the [review sheet](questions_review.md).

## Format

```json
{
  "schema_version": 1,
  "content_status": "source-checked",
  "category": "1A",
  "sources": [
    {"id": "os_made_up", "title": "Made-up page", "url": "https://openstax.org/books/made-up/pages/1"}
  ],
  "questions": [
    {
      "id": "1a.q.small_sum",
      "topic": "enzymes",
      "subtopic": "Adding",
      "prompt": "What is 3 + 4?",
      "options": {"a": "5", "b": "6", "c": "7", "d": "8"},
      "key": "c",
      "hint": "Count up from 4.",
      "explanation": "3 + 4 = 7.",
      "sources": ["os_made_up"]
    }
  ]
}
```

Every field is required, written once, and no others are allowed.

| Field | Rule |
|---|---|
| `content_status` | `source-checked`, once a separate pass has answered every question without the key and agreed. The app refuses anything else. |
| `category` | Matches the file name |
| `sources` | https pages on openstax.org, ncbi.nlm.nih.gov, aamc.org, libretexts.org or wikipedia.org. Not a home page or a search on one. The part after `#` is dropped. |
| `id` | Category in lower case, `.q.`, then a short name. Never reuse one. |
| `topic` | A broad topic of this category |
| `subtopic` | A few words naming what it tests. The report shows it, as in: Go over “Adding” in your course notes. Use the same words for the same idea, because the report counts repeats. |
| `options` | Exactly `a` to `d`, shown in that order. Two may not differ only by punctuation. A difference only in case gets a warning, since genotypes need it. |
| `key` | The right option |
| Question's `sources` | At least one from OpenStax, NCBI or the AAMC |

Text is plain, trimmed and holds no links. Never name an option by its letter, as in "The answer is C", and never use "all of the above". Don't put the answer in the hint. Spread the right answers over the four positions.

## Writing hints and explanations

- **Hint:** point to the next question to ask. Never state the fact being tested, or rule options out.
- **Key:** when the prompt asks why, give a cause. Don't repeat the observation in other words.
- **Explanation:** say what physically happens. “ADP signals demand” isn't a mechanism. If no source supports the mechanism, ask for the narrower claim that one does support.
- **Setup:** don't reuse a textbook's experiment or example, even in new words. That tests memory of the page.
- **Side facts:** leave out anything the answer doesn't need, especially if it can be misread.

## Ideas

`ideas/<category>.json` says which idea each question and card tests, so that a mistake can be followed by another question on the same idea. A category without a file has no ideas.

```json
{
  "schema_version": 1,
  "category": "1A",
  "topics": {"enzymes": [{"id": "made_up", "name": "Made-up idea", "mix_up": "Thinks 3 + 4 is 8"}]},
  "questions": {"1a.q.small_sum": "enzymes.made_up"},
  "cards": {"1a.some_card": "enzymes.made_up"}
}
```

- Each broad topic has 3 to 8 ideas. The example is cut short.
- `name` has at most 6 words. `mix_up` is the most common wrong belief, in at most 15 words. The student sees it, and it is sent to the tutor.
- Every question and card of the category has exactly one idea, from its own topic. A card on a narrower topic takes one from the broad topic above it.
- Aim for at least 2 questions per idea.
- Add, remove or rename a question or card in both files at once, or the ideas no longer load.

## Changing a file that has shipped

- **Fix wording** of the hint or explanation under the same ID. The same goes for capitals, spacing and punctuation in the prompt.
- **Fix the prompt, options or a wrong key** under the same ID only if it still asks the same thing and each letter still means the same thing. Stored answers hold the letter, and are scored again by the new key. The check compares every question with the release tags and stops on a change like this until [`question_changes.json`](question_changes.json) gives the ID and the reason, such as `{"1a.q.small_sum": "The key was wrong."}`. After the next release the check asks for the entry to be removed.
- **Ask something else** under a new ID.
- **Withdraw a question** by deleting it. The app stops showing it and leaves it out of results. Her answers stay stored, and return if the question does.

## Checks

The app checks only the structure at launch, to start quickly. These check everything, and CI runs them. The first needs the release tags (`git fetch --tags`).

```
python3 fixtures/check_questions.py
python3 fixtures/check_questions.py --self-test
python3 fixtures/check_ideas.py
python3 fixtures/check_ideas.py --self-test
Packages/DendriteCore/test.sh
```
