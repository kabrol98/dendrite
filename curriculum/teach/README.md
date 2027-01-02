# Points for "Teach Pip"

In [Teach Pip](../../docs/learning.md#teach-pip) the student explains a topic to a made-up classmate, and the app shows which points she covered. One file for each topic, `<topic id>.json`:

```json
{"topic": "<topic id>", "opening": "the first question, which leaves her to explain",
 "points": [{"id": "short_name", "claim": "lesson.<topic id>.claim.<name>", "step": "title of the lesson's step that teaches it",
             "text": "the claim, word for word", "enough": "what she has to say for the point to count",
             "question": "what Pip asks if she leaves it out", "answer_words": ["…"],
             "sources": ["the claim's pages"]}]}
```

- 3 to 5 points, each a claim of that topic's lesson that has been checked there. `text` and `sources` are copies, and the checker compares them. So no science is written here.
- `text` is what she reads as the right version. `enough` goes to ChatGPT with it, and is never shown. It can ask for less than the claim says, never for more. It starts with "Says".
- No question may give an answer away, also not that of another point. `answer_words` are the words of `text` that do, and the checker refuses them in every question of the file, with a few other ways to say them (`SAME` in the checker). A question can't be one for yes or no, and it names the lesson's case if the answer depends on it.
- Her place is saved with the IDs. A point that means something else needs a new one.

`python3 fixtures/check_teach.py` checks the files. It also checks [`fixtures/teach_explanations.json`](../../fixtures/teach_explanations.json): made-up explanations with the points a careful person would credit, for trying the judging with real ChatGPT. The app applies the structural rules too (`TeachTopics.swift`).
