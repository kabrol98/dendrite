# Xcode Cloud setup for Dendrite

Apple Developer Program membership includes **25 free Xcode Cloud compute hours per month**. That is enough to run iPadOS tests on release candidates and ship keyless TestFlight builds without paying for macOS CI minutes or storing signing certificates in GitHub Secrets.

## Compute-hour rules to keep in mind

- **25 hours/month included** with an active Apple Developer Program membership.
- **Parallel actions count separately.** Two actions running in parallel for 10 minutes consume 20 compute minutes, not 10.
- **Unused hours do not roll over** to the next month.
- Keep Xcode Cloud workflows focused on what needs Apple's managed macOS + signing environment (iOS tests on `main`/release branches and TestFlight archives), and leave fast deterministic checks on GitHub Actions `ubuntu-latest`.

## Recommended pairing with GitHub Actions

| Check | Where it runs | Why |
|---|---|---|
| Curriculum & fixture validation (`fixtures/check_*.py`), script unit tests | GitHub Actions (`ubuntu-latest`, `content-checks`) | Free/fast (~15 s); runs on every PR and push |
| Path-filtered Swift/Xcode PR checks | GitHub Actions (`xcode-27`, skipped on docs/curriculum/scripts-only PRs) | Avoids burning macOS runners on content or doc PRs |
| Keyless TestFlight archive & upload (plus optional release-branch iPad tests) | Xcode Cloud | Native Apple signing and App Store Connect delivery with no `.p12`/`.p8` secrets in GitHub |

## Initial setup in Xcode / App Store Connect

1. **Connect the repository** in Xcode (**Integrate → Create Workflow…**) or App Store Connect (**Xcode Cloud → Get Started**) and grant read access to this repository.
2. **Project and scheme:**
   - Project: `ios/Dendrite.xcodeproj`
   - Scheme: `Dendrite`
   - **Post-clone script (`ios/ci_scripts/ci_post_clone.sh`):** Located directly alongside `ios/Dendrite.xcodeproj` so Xcode Cloud auto-detects and runs it before archive/test. It fetches `v*` git tags, hydrates gitignored `ios/Signing.local.xcconfig` from workflow environment variables (`DENDRITE_BUNDLE_ID` / `DEVELOPMENT_TEAM`), and runs the full `fixtures/check_*.py` curriculum/fixture suite.
3. **Signing and bundle ID (no secrets in git):**
   - `ios/Signing.xcconfig` defaults `DENDRITE_BUNDLE_ID` to `local.dendrite.app` and leaves `DEVELOPMENT_TEAM` unset.
   - Do **not** commit `ios/Signing.local.xcconfig`, `.p8` keys, or team/bundle identifiers.
   - In the Xcode Cloud workflow's **Environment → Environment Variables**, add `DENDRITE_BUNDLE_ID` (your registered App Store Connect bundle ID) and optionally `DEVELOPMENT_TEAM` (marked Secret if desired). `ios/ci_scripts/ci_post_clone.sh` writes them into gitignored `ios/Signing.local.xcconfig` on the ephemeral Xcode Cloud runner while Xcode Cloud manages signing automatically under your Apple Developer Team.
4. **Workflow 1 — Keyless TestFlight upload (recommended primary workflow):**
   - **Start condition:** Tag changes matching `v*` (or manual start from `main`, matching Dendrite's rule that releases require explicit owner approval).
   - **Action:** **Archive** (`iOS`, scheme `Dendrite`, Deployment Preparation: **TestFlight (Internal Testing Only)**).
   - **Post-action:** **TestFlight Internal Testing** (select your internal tester group).
   - Avoid adding redundant parallel test actions in the same workflow unless needed, since each parallel action counts separately toward the 25 hours.
5. **Workflow 2 — Optional `main` iPad simulator test run:**
   - **Start condition:** Branch changes on `main` (file conditions limited to `ios/**` and `Packages/**` so docs/curriculum merges consume 0 Xcode Cloud minutes).
   - **Action:** **Test** on a single iPad simulator (e.g. iPad Air 11-inch). Do not enable a multi-device matrix unless you have compute budget to spare.

## Local keyless alternative

For ad-hoc headless uploads from a Mac without opening Xcode or unlocking the GUI Keychain, use [`scripts/upload-testflight.sh`](../scripts/upload-testflight.sh) with an App Store Connect API Key (`.p8`) stored locally and referenced from gitignored `ios/AppStoreConnect.local.env`:

```sh
./scripts/upload-testflight.sh --dry-run
./scripts/upload-testflight.sh --upload
```
