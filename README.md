<img src="assets/icon.svg" alt="Dendrite logo: a branching nerve cell drawn like a small plant" width="96">

# Dendrite

An open-source MCAT study companion for iPad. The student already has a course. Dendrite helps her connect today's lesson to yesterday's, retrieve what she learned and apply it to a new problem.

**Status** Version 0.3.0 of the [iPad app](ios/README.md) has a daily review, recall and guided lessons for every topic, practice questions, a practice exam calendar, progress and a tutor that uses your own ChatGPT plan. It is in private testing; there is no App Store release. See the [results](docs/tasks/000-results.md). Agents start with [AGENTS.md](AGENTS.md). The visual design is [Garden](docs/design/README.md).

## Project map

- [Current state, decisions and Mac setup](docs/handoff.md)
- [What the app does, content rules and milestones](docs/product.md)
- [Teaching behavior and worked sessions](docs/tutor.md)
- [Student model and progress](docs/learning.md)
- [Local architecture and privacy](docs/architecture.md)
- [The iPad app: build, test and code map](ios/README.md)
- [Garden design and notes](docs/design/README.md)
- [Release rehearsal](docs/tasks/001-release.md)
- [Example curriculum](curriculum/sample.json) and [synthetic learner](fixtures/session.json)

## First useful outcome

After logging yesterday's transcription and translation lessons, start gene regulation with a relevant recall question. Save a mistaken answer and revisit it offline. A student who wants to drill amino acids can jump straight to practice without opening chat.

## Verify the examples

Run `python3 fixtures/check.py` from this directory. Uses only the standard library. Examples illustrate contracts, not production content.

Licensed under the [MIT License](LICENSE). No real student records, course screenshots or credentials belong in this repository.
