# Dendrite

An open-source MCAT study companion for iPad. The student already has a course. Dendrite helps her connect today's lesson to yesterday's, retrieve what she learned and apply it to a new problem.

**Status** Design and engineering handoff. No student app yet. A [disposable test app](ios/README.md) has signed in with ChatGPT and used a Pro plan from an iPad; see the [results](docs/tasks/000-results.md). Agents start with [AGENTS.md](AGENTS.md). The visual design is [Garden](docs/design/README.md).

## Project map

- [Current state, decisions and Mac setup](docs/handoff.md)
- [Interview synthesis, scope and milestones](docs/product.md)
- [Teaching behavior and worked sessions](docs/tutor.md)
- [Student model and progress](docs/learning.md)
- [Local architecture and privacy](docs/architecture.md)
- [Garden design and notes](docs/design/README.md)
- [Release rehearsal](docs/tasks/001-release.md)
- [Example curriculum](curriculum/sample.json) and [synthetic learner](fixtures/session.json)

## First useful outcome

After logging yesterday's transcription and translation lessons, start gene regulation with a relevant recall question. Save a mistaken answer and revisit it offline. A student who wants to drill amino acids can jump straight to practice without opening chat.

## Verify the examples

Run `python3 fixtures/check.py` from this directory. Uses only the standard library. Examples illustrate contracts, not production content.

Licensed under the [MIT License](LICENSE). No real student records, course screenshots or credentials belong in this repository.
