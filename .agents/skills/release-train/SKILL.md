---
name: release-train
description: Prepare, archive, verify, and upload a Dendrite release to TestFlight or a physical iPad. Use whenever bumping version/build numbers, updating What's new, rehearsing an iPad install, running `scripts/upload-testflight.sh`, or shipping a staging or student build.
---

Ship clean, verifiable Dendrite builds to TestFlight or a physical iPad without signing mix-ups, locked-Keychain stalls, or unverified regressions.

## Pre-Release Checklist

1. **Confirm release target and approvals:**
   - **Staging (owner's iPad / internal owner group):** Safe to ship once automated tests, Release archive sanity checks, and code review pass.
   - **Student prod (the student's iPad / TestFlight group):** Block on bugs, regressions, data-loss risks, or unfinished features that need staging verification first. Uploads, tester invitations, and student-device installs each require explicit owner approval (see [AGENTS.md](../../../AGENTS.md)).
   - Ship one cohesive train unless the user explicitly asks for multiple separate prototype builds.
2. **Verify version, build number, and release notes:**
   - Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` cleanly in `ios/Dendrite.xcodeproj/project.pbxproj`.
   - Update `WhatsNew.released` in `ios/Dendrite/Study/WhatsNew.swift` (never reuse or rename an existing ID; check every line against real code).
   - Confirm `Tour.features` still matches current onboarding settings.
3. **Verify signing config before archiving:**
   - Confirm `ios/Signing.local.xcconfig` exists and has the right `DEVELOPMENT_TEAM` and `DENDRITE_BUNDLE_ID` (`com.kabrol.dendrite` for TestFlight; `com.kabrol.dendrite.dev` only for local dev installs). Never edit signing inside `project.pbxproj`.
4. **Run automated gates:**
   - `python3 scripts/content_pipeline.py run-checks`
   - `Packages/DendriteCore/test.sh`
   - `ios/test.sh`
   - Confirm GitHub CI (or Xcode Cloud) is green on the exact commit being archived.
5. **Archive & verify binary sanity (before upload):**
   - Run `./scripts/upload-testflight.sh --dry-run` (or unsigned Release build check) and verify:
     - Bundle ID and version/build match the intended release.
     - No `-demo`, `MockProvider`, or `LiveCheck` symbols appear in the Release binary.
     - Bundled curriculum assets (questions, cards, lessons, passages, drills) are present.
6. **Upload headlessly (no GUI Keychain dependency):**
   - Prefer `./scripts/upload-testflight.sh --upload` using the App Store Connect API Key (`.p8`) configured in gitignored `ios/AppStoreConnect.local.env`, or trigger an Xcode Cloud TestFlight workflow (see [docs/xcode-cloud.md](../../../docs/xcode-cloud.md)).
   - Never commit `.p8` keys, `.env` files, `.ipa` archives, or signing IDs.

## Completion Criterion

Report back to the owner with:
- Exact version, build number, git commit SHA, and upload destination (TestFlight / physical iPad).
- What was verified (macOS tests, simulator tests, upgrade/restore rehearsal) vs untested (physical iPad, Apple Pencil, real ChatGPT, VoiceOver).
- A short UI/UX verification checklist for the owner's staging test, plus any known bugs that should hold student rollout.
