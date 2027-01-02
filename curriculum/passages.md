# Passages

Original science passages, each an invented study with 4 to 7 questions. One JSON file per passage in `passages/`, named after its ID. Put nothing else in that folder. If it is empty or missing, there are no passages.

The app ships the folder and shows them in [Science passage](../docs/tasks/009-passages.md).

## Format

```json
{
  "schema_version": 1,
  "content_status": "source-checked",
  "id": "bb.p.short_name",
  "section": "BB",
  "title": "Made-up title",
  "data": "invented",
  "sources": [{"id": "os_x", "title": "Made-up page", "url": "https://openstax.org/books/made-up/pages/1"}],
  "blocks": [
    {"kind": "text", "text": "One paragraph that mentions Table 1 and Figure 1."},
    {"kind": "table", "label": "Table 1", "caption": "Made-up rates", "columns": ["Group", "Rate (µM/s)"], "rows": [["Control", "12"]]},
    {"kind": "chart", "label": "Figure 1", "caption": "Made-up rates", "style": "line",
     "x": {"label": "Substrate", "unit": "µM", "scale": "linear"}, "y": {"label": "Rate", "unit": "µM/s", "scale": "linear"},
     "series": [{"name": "No inhibitor", "points": [{"x": 0, "y": 0}, {"x": 5, "y": 10, "error": 1}]}]}
  ],
  "questions": [
    {"id": "bb.p.short_name.q1", "topic": "enzymes", "subtopic": "Adding", "needs_passage": true, "prompt": "What is 3 + 4?",
     "options": {"a": "5", "b": "6", "c": "7", "d": "8"}, "key": "c", "hint": "Count up from 4.", "explanation": "3 + 4 = 7.", "sources": ["os_x"]}
  ]
}
```

Every field is required except a point's `error`, and no others are allowed. Questions and sources follow [the rules for starter questions](questions.md#format), and these:

| Part | Rule |
|---|---|
| `id` | The section in lower case, `.p.`, then a short name. Questions add `.q` and a number, each used once. See [Replacing a question](#replacing-a-question). |
| `section` | `BB`, `CP` or `PS` |
| `data` | `invented`. Never use a real study's numbers. |
| Text | 250 to 400 words over all text blocks, 450 in `PS`. Each block is one paragraph. |
| Exhibits | At most 2. Charts are Figure 1 and 2, tables are Table 1 and 2, in order. The text mentions each one, and at least one question needs it. |
| Table | 2 to 5 columns and 1 to 7 rows. No cell is blank: write “Not measured”. |
| `topic` | A broad topic that the syllabus lists in the passage's section, in `category` or `also_in` |
| `needs_passage` | `false` if outside knowledge is enough. At most a third of a passage's questions. |

Use real symbols, such as 10⁻³ and →. Never use Markdown or LaTeX. Never describe a chart's colors, because the app chooses them.

**Charts** have 1 to 4 series of at most 12 points.

| `style` | `x` | Points |
|---|---|---|
| `line` | `label`, `unit`, `scale` | `x` and `y`, with `x` going up |
| `scatter` | The same | `x` and `y` |
| `bar` | Only `label` | `category` and `y`. Every series has the same categories in the same order. |

`scale` is `linear` or `log`, and always `linear` for bars, which start at zero. On a log scale every value is above 0, and so is the low end of its error bar. `error` is how far the bar reaches each way, so the caption has to say what it shows. Give a quantity without a unit, such as pH, the unit `""`.

## Replacing a question

Passages have shipped since 0.6.1 (18), commit `dcc8c96`. Stored answers hold only a question's ID and an option's letter, so a released question keeps its prompt, options and key. Its hint, explanation, `needs_passage` and topic can change, and it can be dropped.

To replace one, delete it and put the new question in its place, with the passage's next number that was never used: after `.q5` comes `.q6`. Numbers can therefore be out of order and higher than the number of questions. [What the app does then](../docs/tasks/009-passages.md#rules).

[`passages_released.json`](passages_released.json) lists every question that ever shipped with its topic, its key and a fingerprint of its prompt, options and key. It also names the commit of each release. The app ships the file, to know which answers to withdrawn questions were right. After each release, run this with the commit it was built from, which must be in `main`, and commit the file. It only adds: it reads that commit and not your files, and never changes or drops an entry.

```
python3 fixtures/check_passages.py --record-release COMMIT
```

## Checks

```
python3 fixtures/check_passages.py
python3 fixtures/check_passages.py --self-test
Packages/DendriteCore/test.sh
```

The first fails on faults and prints warnings for soft limits, such as the word count. It can't tell whether a question really needs the passage, or whether the data fit the text. It also fails if a released question has another prompt, options or key, or if `passages_released.json` differs from the commits it names. A commit that a shallow clone lacks is listed as `NOT CHECKED`.
