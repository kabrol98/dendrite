# 008: Equations and pathways

Two more kinds of recall, practiced from a topic's page in Recall. Everything works offline and without the tutor.

| File | Code | Cards |
|---|---|---|
| [equations.json](../../curriculum/equations.json): 79 equations, 224 unknowns | `EquationDeck`, `NumberAnswer`, `Formula` | `eq.ohm.solve`, `eq.ohm.recall` |
| [pathways.json](../../curriculum/pathways.json): 15 pathways, 89 steps | `PathwayDeck` | `path.glycolysis.order`, `path.glycolysis.hexokinase.enzyme`, `path.glycolysis.hexokinase.control` |

Both files are marked as pending human review.

## Drills

| Exercise | Cards | The student | Graded |
|---|---|---|---|
| `solve` | 79 | Works out one unknown and types a number. The unknowns take turns. | By the app, usually within 5% |
| `equation` | 79 | Recalls the equation from its name and use | By the student |
| `order` | 15 | Puts up to 6 steps in order | By the app |
| `enzyme` | 55 | Types the enzyme of a reaction | By the app, with small spelling mistakes allowed |
| `control` | 21 | Recalls what speeds a step up or slows it down | By the student |

- The numbers and the steps come from the card's ID and how many answers it has (`CardSchedule.timesAnswered`). So a relaunch shows the same question and an answer brings another. Two tests pin the first question: changing the generator or a list of values changes what a student has open.
- Steps with the same `place` can come in either order.
- "Transketolase" alone, where the answer is two enzymes, or "carbamoyl phosphate synthetase" without its number is true but not the whole answer. It reads as `.incomplete`: the card asks for the rest, keeps the text and records nothing, as for a functional group. Two enzymes count in either order.
- "Dehydrogenase" alone, or a number in another unit, asks again and records nothing.
- A unit passes in other letters only if they don't make it another unit: "ml" is mL, but "mm" is not mM.
- Steps in order name their enzymes in the answer, so none of that pathway's enzyme cards comes right after.

## Scheduling

These cards are not core. They join the [daily review](../learning.md#one-daily-review) once answered, with the same intervals and the same 30 minutes, and can be skipped or hidden like a fact. The app guesses 90 seconds for a problem, 60 for an ordering, 40 for a rated card and 20 for an enzyme. These are guesses, not measurements.

## Storage

No new table. One setting, `drills.missed`, says [which problem or order she last missed](#working-on-a-gap). An answer is a `FactReview` under the card's ID, as for a fact: `.typed` for the graded drills, `.shown` and `.rated`. The same card can be open in a topic session and in the daily review, so an unfinished session saves the count its question was made from (`RecallSession.Round.number`). Sessions saved earlier open without it. If an update changes what an open card shows, its text and verdict go, as for a fact (`Round.wording`), and the answers already saved stay.

## Screens

`CardView` shows all five, with the parts in `Views/DrillViews.swift`.

- **Ways in:** a topic's page lists the exercises it has, and a mix takes turns between them. After the first answer, the card also comes up in the daily review. "Look through the cards" shows the equations and pathways too.
- **Solve:** the numbers, their units and what to find. The name of the equation shows only with the answer, since finding it is part of the problem. The worked steps use the same numbers.
- **Order:** drag a step by its handle, or use its two arrows. VoiceOver also has both moves as actions on the step. Nothing can be checked until a step has moved, because the first order is never right. The answer shows the right order and where each misplaced step was.
- **A deck that can't be read** is left out. The rest of the app works, and saved answers stay.

## Working on a gap

[Work on a weak topic](../learning.md#working-on-a-gap) goes over missed drills too, and [the tutor](../tutor.md#working-on-a-gap) is sent the same text, made by `DrillText`:

| Drill | Shown and sent |
|---|---|
| `equation` | Name, what it is for, the equation, and what its letters and constants mean |
| `solve` | The numbers and what to find, her number with its unit, the answer, the equation's name and the worked steps |
| `order` | The steps as shuffled with the ones before and after, her order, the right order and the reactions |
| `enzyme` | The step and its reaction, what she typed, and the enzyme |
| `control` | The step with its enzyme and reaction, and its controls |

A saved answer doesn't say which problem or order it was for. Counting the answers before it can be wrong, because one card can wait in two sessions. So each miss also saves that number with a fingerprint of the text, in the setting `drills.missed`, for the latest miss of each card. When an update has changed a word since, or nothing says which words her answer was for, she gets the problem or order in its new words, and her answer, which was for the old ones, is neither shown nor sent. Without the number, as for misses from before this was added, or when a damaged backup holds a number the card can't have had, the problem or order is left out.

## Checks

```
DENDRITE_EXPORT=FILE Packages/DendriteCore/test.sh --filter exportsProblemsForTheCheck
python3 fixtures/check_equations.py --generated FILE
python3 fixtures/check_equations.py --self-test
python3 fixtures/check_pathways.py
python3 fixtures/check_pathways.py --self-test
```

The first two compare 1,000 of the app's problems for each unknown with a separate solver, and check units and ranges. The pathways check balances every reaction in carbon, nitrogen, phosphate, coenzyme A and electrons. It can't tell whether a control, a location or a one-way label is right.
