# Worked mistakes

For "Fix Pip's mistake": a made-up student's worked answer with one first wrong step, its fix, and a new question on the same idea. One file for each topic, `<topic id>.json`, holds a list:

```json
{"id": "wm.<topic>.<name>", "topic": "<topic id>", "idea": "<topic id>.<idea id in curriculum/ideas>",
 "problem": "…", "steps": ["…", "…", "…"], "wrong_step": 2,
 "why": "why that step is wrong, and what is right",
 "fixed_steps": ["…"],
 "question": {"prompt": "…", "options": ["…", "…", "…", "…"], "key": 0, "explanation": "…"},
 "sources": [{"url": "…", "claim": "…"}]}
```

- 3 to 5 steps. `wrong_step` counts from 1, `key` from 0. Every step before the wrong one is right, and later ones follow from the error.
- `fixed_steps` is the whole worked answer put right.
- The app names the question's subtopic after the idea and makes its hint from the idea's mix-up. The hint only shows when the question comes back.
- At least one source is on a site that `check_questions.py` trusts. Each says which claim it supports.
- Answers are stored under the ID. A question that asks something else needs a new one. Once released, its prompt, options, their order and the key must stay, or the reason goes in `curriculum/question_changes.json`.

`python3 fixtures/check_worked_mistakes.py` checks the files. The app and DendriteCore apply the structural rules too (`WorkedMistakes.swift`).
