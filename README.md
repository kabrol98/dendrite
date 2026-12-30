# Dendrite

An open-source MCAT study companion for iPad. The student already has a course. Dendrite helps her connect today's lesson to yesterday's, retrieve what she learned and apply it to a new problem.

**Status** Design and engineering handoff. No app binary or validated provider integration yet. Use [AGENTS.md](AGENTS.md) to start the [auth demo](docs/tasks/000-auth.md). The design track can proceed independently using synthetic data.

## Project map

- [Interview synthesis, scope and milestones](docs/product.md)
- [Teaching behavior and worked sessions](docs/tutor.md)
- [Student model and progress](docs/learning.md)
- [Local architecture and privacy](docs/architecture.md)
- [Design brief](docs/design/README.md)
- [Release rehearsal](docs/tasks/001-release.md)
- [Example curriculum](curriculum/sample.json) and [synthetic learner](fixtures/session.json)

## First useful outcome

After logging yesterday's transcription and translation lessons, start gene regulation with a relevant recall question. Save a mistaken answer and revisit it offline. A student who wants to drill amino acids can jump straight to practice without opening chat.

## Verify the examples

Run `python3 fixtures/check.py` from this directory. Uses only the standard library. Examples illustrate contracts, not production content.

Open-source intent. Select a license before publishing. No real student records, course screenshots or credentials belong in this repository.
