# Release rehearsal • separate assignment after spike

Goal: the student can update and recover away from the developer's Mac. Use internal TestFlight if paid membership and restricted App Store Connect access are acceptable. Confirm eligibility and least privilege before inviting anyone. External testing is an alternative with beta review. No in-app executable updater.

1. Verify enrollment, stable bundle ID, signing, build numbers and current Apple rules. Enable internal automatic distribution and device automatic updates. Start with manual signed uploads. Keep signing secrets out of source and untrusted CI.
2. Install build A through TestFlight. Log in, create a sample study record and export a backup. Publish B with a harmless visible change and migration. Test over a different network without the developer's Mac. Verify automatic delivery, manual Update, marker, history, ink and credentials or self-service reauthorization.
3. Test importing a backup on a clean test install using synthetic data. Check app version and sanitized error copy. Simulate a missed release. Record results and unresolved issues.
4. Builds expire after 90 days. Target a fresh upload every 45 days and monitor successful availability, signing and membership. Automate later. No maintenance automation is installed by this handoff.

Student recovery card: Open TestFlight, select Dendrite and tap Update if available. If expired with no new build, contact the maintainer for a fresh upload. Avoid deleting the app to troubleshoot because local data may be lost. For sign-in failure reconnect from Settings. Share only the sanitized diagnostic code and build number.

## Version numbers

Agreed with the owner on 2027-01-01, after four versions in one day.

| Number | Goes up when |
|---|---|
| Build, as in 0.6.1 (**19**) | Every upload. Never reused. |
| Last, as in 0.6.**1** | A round of fixes reaches the student. |
| Middle, as in 0.**6**.1 | The student gets a milestone she would notice. At most every couple of weeks. |
| 1.0 | The version frozen on March 5, two weeks before the exam. |

Uploads for the owner's testing change only the build number. Never go back to a lower version: TestFlight may treat it as older.

References: https://developer.apple.com/testflight/ and https://testflight.apple.com/
