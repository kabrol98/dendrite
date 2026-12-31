# Starter questions

One JSON file per content category in [`questions/`](questions), such as `1A.json`. The whole folder ships with the app, so put nothing else in it. It is empty for now, and while it is empty the app shows no way into study sessions.

Aim for 5 questions per broad topic. A broad topic is one whose `parent` in [`syllabus.json`](syllabus.json) is a category; there are 139.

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

Every field is required and no others are allowed.

| Field | Rule |
|---|---|
| `content_status` | `source-checked`, once a separate pass has answered every question without the key and agreed. The app refuses anything else. |
| `category` | Matches the file name |
| `sources` | https pages on openstax.org, ncbi.nlm.nih.gov, aamc.org, libretexts.org or wikipedia.org. Not a home page. The part after `#` is dropped. |
| `id` | Category in lower case, `.q.`, then a short name. Never reuse one. |
| `topic` | A broad topic of this category |
| `subtopic` | A few words naming what it tests. The report shows it, as in: Go over “Adding” in your course notes. Use the same words for the same idea, because the report counts repeats. |
| `options` | Exactly `a` to `d`, shown in that order |
| `key` | The right option |
| Question's `sources` | At least one from OpenStax, NCBI or the AAMC |

Text is plain, trimmed and holds no links. Never name an option by its letter, and never use "all of the above". Don't put the answer in the hint. Spread the right answers over the four positions.

## Changing a file that has shipped

- **Fix wording or a wrong key** under the same ID. Old answers are scored again by the new key, so keep what each option means.
- **Ask something else** under a new ID.
- **Withdraw a question** by deleting it. The app stops showing it and leaves it out of results. Her answers stay stored, and return if the question does.

## Checks

```
python3 fixtures/check_questions.py
python3 fixtures/check_questions.py --self-test
Packages/DendriteCore/test.sh
```
