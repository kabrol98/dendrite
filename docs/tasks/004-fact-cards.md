# 004: Fact cards in Recall

The [syllabus cards](../../curriculum/cards/README.md), beside the amino acid exercises. Everything is local and offline.

## Scheduling

| Subject | Rule |
|---|---|
| Scheduled | Core cards, and any other card the student adds. The rest can be browsed by topic. |
| Typed cards | Right when due: back after 1, 3, 7, 14, then every 30 days. Wrong or shown: after 3 other fact cards, then the next day. |
| Cards the student rates | The [drawing rule](../learning.md#self-rated-drawings). Ratings never count as typed answers or towards a milestone. |
| Order | Due cards, then cards she added, then new core cards in file order. |
| I know this already | Stops scheduling the card. Its results stay. |
| Looks wrong | Hides the card and leaves it out of every result. |
| Undo | In the notice, or later from Hidden and skipped. The card returns to where it was. |

Today, Recall and Coming up all count from one `FactSchedule.Offer`, which also picks the next card.

## New cards

`NewCardPlan` sets the number of new core cards for each day:

- None on a practice exam day, the day after, or in the 14 days before the MCAT.
- Otherwise it spreads the cards left over two thirds of the usable days left, worked out again each day. They run out before the last two weeks, even after a few missed days.
- At least 10 a day, because the deck will grow and later categories need the later days. At most 40.
- She can ask for 10 more at a time, on any day. That lasts until midnight and survives a relaunch.
- Cards she adds herself are offered at once and don't use the limit.

## Typed answers

`TypedAnswers` allows one mistake in a word, or two in a word of ten letters or more, and at most two in all. It then shows the right spelling.

- Words of up to four letters, numbers and signs must be exact: "complex III" is not "complex II".
- A word that is another real term is wrong, never a typo. The terms are every word in the cards, topics and amino acids, plus `lookalikes`.
- Text as close to another term as to the answer asks for another try and records nothing.

A package test checks every accepted answer in the deck against every other. When a new category has easily confused terms that no card mentions, add them to `lookalikes`.

## Storage

Migration `v5-fact-cards` adds `fact_reviews` and `fact_marks` and changes no other table. Both are in backups, and older backups restore without them. A row this version cannot read is skipped, counted and kept, as in the question bank.

The cards are not stored. An answer keeps the card's ID and how it was marked at the time, so correcting a key does not change old answers. Answers for a card that no longer ships stay in the file but are not shown.

As with session answers, these are not in `study_events`. Prep goals and the tutor do not see them yet.

A card file that cannot be read is left out. If none can be read, the app opens without fact cards and keeps the answers.
