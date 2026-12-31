# 004: Fact cards in Recall

The [syllabus cards](../../curriculum/cards/README.md), beside the amino acid exercises. Everything is local and offline.

## Scheduling

| Subject | Rule |
|---|---|
| Scheduled | Core cards, and any other card the student adds. The rest can be browsed by topic. |
| Typed cards | Right when due: back after 1, 3, 7, 14, then every 30 days. Wrong or shown: after 3 other fact cards, then the next day. |
| Cards the student rates | The [drawing rule](../learning.md#self-rated-drawings). Ratings never count as typed answers or towards a milestone. |
| I was right | After a typed miss. The answer then counts as the student's own "Got it", never as a typed success. |
| Order | Due cards, then cards she added, then new core cards in file order. |
| I know this already | Stops scheduling the card. Its results stay. |
| Looks wrong | Hides the card and leaves it out of every result. |
| Undo | In the notice, or later from Hidden and skipped. The card returns to where it was. "I was right" can be undone later from Browse cards. |

Today, Recall and Coming up all count from one `FactSchedule.Offer`, which also picks the next card.

## New cards

`NewCardPlan` sets the number of new core cards for each day:

- None on a practice exam day, the day after, or in the 14 days before the MCAT.
- Otherwise it spreads the cards left over two thirds of the usable days left, worked out again each day. They run out before the last two weeks, even after a few missed days.
- At least 10 a day, because the deck will grow and later categories need the later days. At most 40.
- She can ask for 10 more at a time, on any day. That lasts until midnight and survives a relaunch.
- Cards she adds herself are offered at once and don't use the limit.

The app says every core card will come in time only when that is so. `NewCardPlan.leftOver` counts the cards that can't come before the last two weeks, even at 40 a day, and the screens name that number. Without an MCAT date ahead there is nothing to count against, so they ask for one.

Today and Recall show a rough time beside the count: 20 seconds for a typed review, 40 for a rated one or a new typed one, and 60 for a new rated one. These are guesses, not measurements. Until the first answer of the day, a line says why there are that many.

## Typed answers

`TypedAnswers` allows one mistake in a word, or two in a word of ten letters or more, and at most two in all. It then shows the right spelling.

- Spacing never matters in "+ 1", "5.7kJ/mol", "ΔG < 0" or "vitamin B-3", nor between a number and its unit: "15cm" is "15 cm". Another unit or number is wrong.
- The same value in another notation is right: "x^2" for "x²", "H2O" for "H₂O", "Ca2+" for "Ca²⁺", "3e8" or "3*10^8" for "3 × 10⁸", "minus 30.5" for "-30.5", "dG" for "ΔG". An exponent keeps its mark, so "2^4" is never "24" and "10^-7" is never "10-7".
- Capitals never matter, so no card may need them to tell mM from MM. A test checks this.
- A final period and a leading "a", "an", "the" or "in the" are ignored, except in names such as "A site". An abbreviation in parentheses after the answer is fine if the card accepts both.
- Words of up to four letters, numbers and signs must be exact: "complex III" is not "complex II". A plural "s" is always fine.
- A word part with an opposite, such as hypo and hyper or blast and clast, is never a typo of the other, even if no card uses the word. The pairs are in `TypedAnswers.opposing`.
- A word that is another real term is wrong, never a typo. The terms are every word in the cards, topics and amino acids, plus `lookalikes`.
- Text as close to another term as to the answer asks for another try and records nothing.

A package test checks every accepted answer in the deck against every other. After adding cards, also look for real terms that would pass as typos. This prints them, reading the words from a folder of `.txt` science texts such as the private library:

```
DENDRITE_TEXTS=FOLDER Packages/DendriteCore/test.sh --filter noScienceWordPassesAsATypo
```

Add each real term to `lookalikes`, and the others to `harmless` in the test. Without the variable the test is skipped.

## Storage

Migration `v5-fact-cards` adds `fact_reviews` and `fact_marks` and changes no other table. Both are in backups, and older backups restore without them. A row this version cannot read is skipped, counted and kept, as in the question bank.

"I was right" sets `is_claimed` on the answer and keeps the typed text and the original mark, so undoing it restores the miss exactly.

The cards are not stored. An answer keeps the card's ID and how it was marked at the time, so correcting a key does not change old answers. Answers for a card that no longer ships stay in the file but are not shown.

As with session answers, these are not in `study_events`. Prep goals and the tutor do not see them yet. Progress reads the typed ones for [topic labels](../learning.md#stronger-and-weaker-topics).

A card file that cannot be read is left out. If none can be read, the app opens without fact cards and keeps the answers.

## Buttons

`FactModel` holds each button's title and action, and the views only draw them. The tests press the same buttons, so a swapped or missing action fails a test.

## Not done

- New cards come in file order. The order of the student's course isn't known to the app.
- Missing a question in a study session doesn't suggest related fact cards.
