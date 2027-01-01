# Fact cards

One JSON file per content category, such as `1A.json`. Topics come from [`../syllabus.json`](../syllabus.json). Every file is `pending human review`; [`review.md`](review.md) records what has been checked and what was wrong. Every JSON file here ships with the app, which shows them in [Recall](../../docs/tasks/004-fact-cards.md) and sends the ones that cite an allowed site as background for [question top-ups](../../docs/tasks/007-question-top-ups.md).

All 31 categories are written: 1,245 cards, of which 786 are core. Amino acid names, codes, structures and side-chain pKa values stay in the amino acid deck and are not repeated here.

## Format

| Field | Meaning |
|---|---|
| `schema_version` | 1 |
| `content_status` | `pending human review` |
| `category` | Category code; matches the file name |
| `conventions` | Choices made where textbooks differ. Say so in the card too if the answer depends on it. |
| `sources` | `id`, `title`, `url` (https). Nothing else from the source is stored. |
| `cards` | See below |
| `drawings_needed` | `id`, `topic`, `description` for cards that need a picture. Don't fake one in text. |

Each card:

| Field | Meaning |
|---|---|
| `id` | Category in lower case, a dot, then a slug: `1a.enzyme_lowers`. Never rename or reuse one, even after deleting its card. |
| `topic` | A topic ID in the same category |
| `kind` | `typed` or `reveal` |
| `prompt`, `answer`, `explanation` | Plain text. Write formulas and units with Unicode: ΔG°', Ca²⁺, kJ/mol. |
| `accepted_answers` | Typed cards only. Must include every fair way to write the answer. |
| `sources` | One or more source IDs from this file. The first is the textbook page that supports the card. Add a second source for anything that page omits or gets wrong. |
| `core` | Optional. `true` marks a fact worth reviewing daily. Leave it out otherwise; a missing value means not core. |
| `was_core` | Optional. Set it to `true` when a card leaves the core after a version has shipped with it. A student who started the card keeps getting it. Never use it together with `core`. |

**Core** cards are the small set to schedule. The rest stay browsable. There are 786. Aim to stay near 800 across the whole syllabus, so take a weaker card out of core when you add one.

**Typed** cards have one short, definite answer. The app ignores capital letters, spaces, hyphens inside a term and [small spelling mistakes](../../docs/tasks/004-fact-cards.md#typed-answers). It also accepts a missing space before a unit and [other notation for the same value](../../docs/tasks/004-fact-cards.md#typed-answers), so list one form of those. List abbreviations, synonyms, unusual plurals and spelled-out symbols. For a number with a unit, list it with and without the unit. If a fair answer could be marked wrong, use `reveal`.

**Reveal** cards are for explanations, lists and comparisons. The student thinks, reveals the answer and rates themselves. Those ratings must stay separate from scored answers. The loader gives them no `ReviewCard`, so a rating can't become a scored answer.

## Writing rules

1. Test one thing per card. The prompt must make sense alone and have one correct answer.
2. Start from a passage in the private reference library, and claim only what it or a cited second source says. If nothing in the library supports the card's main fact, leave the card out and list it as a gap. Don't fill it from memory.
3. Use your own words. Don't copy or adapt source text, and share no run of eight or more words with it. OpenStax's license (CC BY-NC-SA) doesn't fit this repo's MIT license.
4. Don't use Anki decks, Kaplan, Khan Academy or other prep products, even in paraphrase.
5. Don't put AAMC text in the repo. The outline is a checklist, and any line-by-line mapping stays private.
6. Record the section ID and exact supporting quote in the private evidence file. Never put a quote in this repo. Wikipedia or LibreTexts can only be a second source. Some LibreTexts pages include summaries and learning goals labeled as written by an AI model; don't count those as support.
7. State conventions and conditions, such as pH, standard state or ATP yield.
8. Don't put the answer in the prompt, or make two cards ask the same thing. Don't repeat a question in [`../questions`](../questions) either, or state its answer in the same scenario. A general fact that a question applies is fine.
9. Stay at MCAT depth. Add cards until the topic is covered, then stop.

## Writing cards

The first blind check found 34 cards to fix out of 286. These habits would have caught most of them:

- **Check the book against a second source.** The textbook is sometimes wrong. If it is, say what is true, cite both, and list the card under "Differs from the textbook" in `review.md`.
- **Read around the quote.** Read the sentences before and after it. For a table, read the whole row and its headings; half a row can reverse the meaning.
- **Test absolute words.** For every *all*, *any*, *only*, *cannot*, *needs*, *always* or *never*, look for an exception, including in the other cards. Narrow the claim if you find one.
- **Record gaps.** If a standard fact is missing from the sources, list it in `review.md`. Don't write a vague card that hides it.
- **List spelling variants.** For typed cards, include versions with and without hyphens, singular and plural forms, and common abbreviations. Leave out answers that name something else.

## Checks

```
python3 fixtures/check_cards.py
python3 fixtures/check_cards.py --self-test
Packages/DendriteCore/test.sh
```

The first checks every file and reports coverage by category. The second breaks a valid file in each way the checker should catch.

With the private library at hand, also check that every card has a real quote. Run this once per category:

```
python3 -I fixtures/check_evidence.py --library LIBRARY --evidence cards-1A.json --items curriculum/cards/1A.json
```

It checks library quotes only. Keep support from second sources in a separate private file.

## Changing a category

Each category is its own file, so writers can work at the same time without conflicts.

1. Give each writer their own categories. They edit only those files and don't change `syllabus.json`; topic changes go through one person.
2. Write cards only for topics whose `category` is yours. If a topic lists your category under `also_in`, its cards belong in the other file.
3. Keep to these boundaries:

   | Subject | Goes in |
   |---|---|
   | Hemoglobin affinity (pH, CO₂, 2,3-BPG, CO, fetal) and antibody structure | 3B |
   | Ion channels, hormone classes and signaling | 3A |
   | Digestion and absorption of fat, bile, surfactant and where sperm mature | 3B |
   | How radius affects flow | 4B |
   | Brain regions in behavior | 7A, except the amygdala (6C), cerebellum and autonomic nerves (3A) and smell (6A) |
   | Hormone effects on fuel use | 1D |
   | Chromatography and other separations | 5C |
   | Reaction mechanisms of sugars, lipids and amino acid derivatives | 5D |
   | Heat, entropy, equilibrium and rate laws in general | 5E |
   | The same quantities applied to metabolism and enzymes | 1D and 1A |

4. Have someone other than the writer answer every prompt without seeing the answers and open every source. Add the results to `review.md`.
5. After merging, run the checks over all files together. They catch repeated prompts and IDs across categories, but not two cards that ask the same thing in different words. Compare the answers by reading.

## Changing a card that has shipped

Answers are stored under the card's ID, and the card keeps its due date.

- **Same ID** if anyone who knew the old answer also knows the new one: clearer wording, another number in the same calculation, or a narrower question about the same fact.
- **New ID** if it asks for something else. Delete the old card and never reuse its ID.

## Size

The 1,245 cards cover all 452 topics, between two and three per topic. [`review.md`](review.md#all-categories) has the counts by category and the gaps that remain.

## Drawings

The files describe 65 drawings still needed, all in categories 1A to 2C and 4A to 5E. The files for 3A, 3B and 6A to 10A list none yet, though 3A (neurons), 3B (organs, nephron, heart), 6A (eye, ear), 6B (brain regions) and 9B (population pyramids) would benefit from some.
