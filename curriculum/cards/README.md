# Fact cards

One JSON file per content category, such as `1A.json`. Topics come from [`../syllabus.json`](../syllabus.json). Every file is `pending human review`; [`review.md`](review.md) records what has been checked and what was wrong. No app screen uses these cards yet.

So far 1A and 1D are written. Amino acid names, codes, structures and side-chain pKa values stay in the amino acid deck and are not repeated here.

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
| `id` | Category in lower case, a dot, then a slug: `1a.km_name`. Never rename or reuse one, even after deleting its card. |
| `topic` | A topic ID in the same category |
| `kind` | `typed` or `reveal` |
| `prompt`, `answer`, `explanation` | Plain text. Write formulas and units with Unicode: ΔG°', Ca²⁺, kJ/mol. |
| `accepted_answers` | Typed cards only. Must include every fair way to write the answer. |
| `sources` | One or more source IDs from this file |

**Typed** cards have one short, definite answer. The app compares exact text and ignores only capital letters and outer spaces, so list plurals, abbreviations, hyphen variants and spelled-out symbols. If a fair answer could be marked wrong, use `reveal`.

**Reveal** cards are for explanations, lists and comparisons. The student thinks, reveals the answer and rates themselves. Those ratings must stay separate from scored answers. The current scheduler counts a revealed answer as a miss, so reveal cards can't be scheduled until the app has a rule for self-ratings. The loader gives them no `ReviewCard` for that reason.

## Writing rules

1. Test one thing per card. The prompt must make sense alone and have one correct answer.
2. Start from the fact and use your own words. Don't copy or adapt source text. OpenStax's license (CC BY-NC-SA) doesn't fit this repo's MIT license.
3. Don't use Anki decks, Kaplan, Khan Academy or other prep products, even in paraphrase.
4. Don't put AAMC text in the repo. The outline is a checklist, and any line-by-line mapping stays private.
5. Open the cited page and find the claim in it. A page on the right topic isn't enough. Some LibreTexts pages include summaries and learning goals labeled as written by an AI model; don't count those as support.
6. State conventions and conditions, such as pH, standard state or ATP yield.
7. Don't put the answer in the prompt, or make two cards ask the same thing.
8. Stay at MCAT depth. Add cards until the topic is covered, then stop.

## Checks

```
python3 fixtures/check_cards.py
python3 fixtures/check_cards.py --self-test
Packages/DendriteCore/test.sh
```

The first checks every file and reports coverage by category. The second breaks a valid file in each way the checker should catch.

## Writing the other 29 categories

Each category is its own file, so writers can work at the same time without conflicts.

1. Give each writer one category, or two small ones. They edit only that file and don't change `syllabus.json`; topic changes go through one person.
2. Write cards only for topics whose `category` is yours. If a topic lists your category under `also_in`, its cards belong in the other file.
3. Agree on these boundaries first:

   | Subject | Goes in |
   |---|---|
   | Hemoglobin affinity (pH, CO₂, 2,3-BPG, CO, fetal) and antibody structure | 3B |
   | Hormone classes and signaling | 3A |
   | Hormone effects on fuel use | 1D (done) |
   | Chromatography and other separations | 5C |
   | Reaction mechanisms of sugars, lipids and amino acid derivatives | 5D |
   | Heat, entropy, equilibrium and rate laws in general | 5E |
   | The same quantities applied to metabolism and enzymes | 1D and 1A (done) |

4. Have someone other than the writer answer every prompt without seeing the answers and open every source. Add the results to `review.md`.
5. After merging, run the checks over all files together. They compare prompts and IDs across categories.

Suggested order: 1B, 3A, 3B, 2A and 5D, which have the most facts to recall. The physics categories (4A to 4D) need fewer cards, because most of that work is problem solving.

## Expected size

1A and 1D took 387 cards for 76 topics, about 5 per topic. At that rate all 452 topics come to about **2,300 cards**. Expect roughly 2,000 to 3,000.

This is a rough estimate from two dense biochemistry categories. Physics and sociology may need fewer cards per topic. Counting by outline line instead (3 per line) gives about 4,600, which is probably too high, since many lines elsewhere are single terms or headings.

## Drawings

1A needs 7 drawings and 1D needs 8; both files describe them. Elsewhere, expect:

| Need | Categories |
|---|---|
| Many | 2A (membranes, organelles), 2C (cell division, embryo), 3A (neurons), 3B (organs, nephron, heart), 4A (force diagrams), 4C (circuits), 4D (rays, waves, spectra), 5B (orbitals, shapes), 5D (structures, mechanisms) |
| Some | 1B (DNA, replication), 1C (pedigrees, crossing over), 2B (cells, viruses), 4B (flow, manometers), 4E (energy levels, mass spectra), 5A (titration curves), 5C (chromatography plates, distillation), 5E (energy and phase diagrams), 6A (eye, ear), 6B (brain regions), 9B (population pyramids) |
| Few or none | 6C, 7A, 7B, 7C, 8A, 8B, 8C, 9A, 10A |
