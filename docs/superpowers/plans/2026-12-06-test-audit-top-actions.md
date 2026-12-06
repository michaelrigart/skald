# Acting on the Test Audit's Top Actions Implementation Plan

**Status:** Implemented — PR #5. Completed: do not run this plan again.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The app target's tests run in CI and AGENTS.md names their command; a test fails when a settings change stops re-routing the live pipeline; the audit's two cannot-fail tests and its confirmed core/driver duplicates are gone, with every clipboard-safety check kept.

**Architecture:** One new app type, `PipelineFeed`, takes over CompositionRoot's routing rule, its command stream and its consumer task, and owns the model's two change hooks; `PipelineFeedTests` drives it with a real `SettingsModel` and `LiveRouter`. The rest is a CI step, one AGENTS.md line and test deletions, each deletion proven by mutation checks.

**Tech Stack:** Swift 6, Swift Testing, XcodeGen, `xcodebuild`, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-06-test-audit-top-actions-design.md`, signed at `63b8993af9407bb4cf0fe8c4f5739cf6616c92a5`. One increment; this plan covers all of it. Read the spec's Design section before any task: this plan does not repeat its reasons.

**Base:** `feat/skald-v1` at `d34b894`; the pull request targets `feat/skald-v1`.

## Global Constraints

- **May touch** (the spec's mandate): `.github/workflows/ci.yml`, `AGENTS.md`, `Skald/CompositionRoot.swift`, the new `Skald/PipelineFeed.swift`, `SkaldTests/`, `Packages/SkaldPlatform27/Tests/`, `Packages/SkaldCore/Tests/`, `docs/superpowers/`. Never `project.yml`, `scripts/`, the packages' `Sources/` or any other app source file in a commit.
- **Mutations are never committed.** A mutation check edits a source file (the packages' `Sources/` included), runs the named suite, records the result and restores the file: with `git checkout -- <file>` only when the file is committed and the task itself does not change it; otherwise copy it to the scratch directory before the mutation and copy it back after. One mutation at a time. After the last restore, run the task's suites once more and report that green run. Before you report or the controller commits, `git status --short` lists only the task's own files.
- **Records.** The controller appends each task's reported results (revert checks, and per row and per mutation: file and line, the change, the kept test that failed) to `.superpowers/sdd/2026-12-06-test-audit-top-actions/ledger.md` (not tracked) as each task finishes; the PR body carries them (Done when 3 and 5).
- Run `swift`, `xcodebuild` and `xcodegen` outside the agent sandbox (they fail inside it), each prefixed with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- Every compiling `xcodebuild` passes `-derivedDataPath build/dd.noindex`.
- Regenerate the project after adding or removing an app or app-test file: `mise exec -- xcodegen generate`. `Skald.xcodeproj` is not tracked.
- **Commands** (from the repository root):
  - Core: `swift test --package-path Packages/SkaldCore`, filtered with `--filter <Suite>` while iterating.
  - Platform: `swift test --package-path Packages/SkaldPlatform27`, likewise.
  - App: `xcodebuild test -project Skald.xcodeproj -scheme Skald -derivedDataPath build/dd.noindex -only-testing:SkaldTests CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= OTHER_CODE_SIGN_FLAGS=`; one suite with `-only-testing:SkaldTests/<Suite>`. No `-quiet`: it hides Swift Testing's output. Read the result from the `Test run with N tests in M suites passed` line or the failures above it.
- Swift Testing only (`@Test`, `#expect`, `#require`); no XCTest. Match the surrounding test style; no explanatory comments beyond the doc-comment style already used.
- No CHANGELOG entry: nothing here is visible to a user.
- Implementers and fixers run the suites for what they changed, never the full suite; the controller runs the full suite after the last task. Implementers do not commit.

## Tasks

### Task 1: App tests in CI and in AGENTS.md

**Depends on:** none. Batch 1 with Task 2.
**Files:** `.github/workflows/ci.yml`, `AGENTS.md`.
**Review:** task review (`sp-reviewer`): CI is the merge gate.

- [ ] Add a step at the end of `ci.yml`'s steps, after "Test the verifier" (the Debug app it checks must be built before this command re-signs Debug):
  ```yaml
      - name: Test the app
        run: xcodebuild test -project Skald.xcodeproj -scheme Skald -derivedDataPath build/dd.noindex -only-testing:SkaldTests CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= OTHER_CODE_SIGN_FLAGS=
  ```
- [ ] In AGENTS.md Commands, after "Platform tests", add: `- App tests: \`xcodebuild test -project Skald.xcodeproj -scheme Skald -derivedDataPath build/dd.noindex -only-testing:SkaldTests\` (no \`-quiet\`, which hides the test summary); signed ad hoc, add \`CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= OTHER_CODE_SIGN_FLAGS=\``. Extend the "Without the signing certificate (ad hoc)" bullet by one sentence: the test command also needs `OTHER_CODE_SIGN_FLAGS=`, because the project's Hardened Runtime flag makes library validation refuse an ad hoc test bundle. Keep the file's wrapping (about 100 columns).
- [ ] Check: `mise exec -- xcodegen generate`, then the exact CI command above; expect `Test run with … tests in … suites passed` and `** TEST SUCCEEDED **`. Parse `ci.yml` with a YAML parser (`/usr/bin/ruby -ryaml -e 'YAML.load_file(ARGV[0])' .github/workflows/ci.yml`, or `actionlint` if installed).
- [ ] Report: the summary line, the diff.

### Task 2: Delete the two cannot-fail tests

**Depends on:** none. Batch 1 with Task 1.
**Files:** `Packages/SkaldPlatform27/Tests/SkaldPlatform27Tests/PasteWriterRulesTests.swift`, `Packages/SkaldPlatform27/Tests/SkaldPlatform27Tests/SmokeTests.swift`.
**Review:** controller check.

- [ ] Delete `theCommandVKeyCodeIsAKeyOnTheKeyboard` (PasteWriterRulesTests.swift, at line 802) and the blank line that follows it.
- [ ] Delete `SmokeTests.swift` in the Platform tests (it holds only `linksCore`). Leave Core's `SmokeTests.swift` alone.
- [ ] Check: `rg 'theCommandVKeyCodeIsAKeyOnTheKeyboard|func linksCore' Packages` prints nothing; `rg -n 'CommandV.keyCode' Packages/SkaldPlatform27` still shows the call in `PasteWriter` that `aConfirmedPasteRestoresTheClipboardAndPutsTheCaretBack` runs; the Platform suite passes.
- [ ] Report: the Platform summary line (tests before and after).

### Task 3: PipelineFeed and its test

**Depends on:** Task 1 (its app-test run compiles `Skald/`, which this task changes). Runs alone.
**Files:** create `Skald/PipelineFeed.swift`, `SkaldTests/PipelineFeedTests.swift`; modify `Skald/CompositionRoot.swift`.
**Review:** task review (`sp-reviewer`): CompositionRoot's new wiring (`onSettingsChange`, `onRouted`) is not covered by a test, since no test builds a `CompositionRoot`.

The spec's "The routing check" is the contract: the API, what moves, the test's cases and the source scan. Constraints it leaves to the code:

- The app target defaults to main-actor isolation (`SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor`); declare `PipelineControl` `nonisolated`, as `AppSwitches` is, so the `CheckPipeline` actor's conformance is plainly off the main actor; `extension CheckPipeline: PipelineControl {}` goes in `PipelineFeed.swift`. If `CheckPipeline`'s methods do not satisfy the requirements as written, adjust the protocol, never `Sources/`.
- `PipelineFeed.init` creates the stream and the consumer task exactly as `CompositionRoot.init` does today (lines 93–108): `await pipeline.start()` first, then `.route` → `liveRouter.set` then `pipeline.update(settings:)`, `.pause` → `setPaused`, `.claudeKeyChanged` → `resetClaude()`. It stores the task for `drained()`.
- The feed sets `model.onChange` and `model.onClaudeKeyChange` in its `init`, keeps the last applied settings (today's `applied`), and on a change calls `onSettingsChange?(settings, previous)` and then `reroute()`. A key change yields `.claudeKeyChanged`.
- `reroute()` reads `conditions()`, sets `model.appleUnavailable` and `model.thermalPaused`, builds `Self.router(model.settings, conditions)`, yields `.route(router, model.settings)`, then calls `onRouted?(conditions, router)`.
- `CompositionRoot` keeps a `let feed: PipelineFeed`, made in `init` after `pipeline`, with `conditions: { Self.conditions(claudeKeyPresent: model.claudeKeyStored) }` (the static stays in CompositionRoot, returning `PipelineFeed.Conditions`). In `start()`, where `model.onChange`/`onClaudeKeyChange` are set today, set `feed.onSettingsChange` to today's `settingsChanged` effects (switches, app switches, login item, pause, both hotkeys, in today's order, without `applied` and without the final `applyRouting()`) and `feed.onRouted` to `refreshStatus(_:_:)`. `applyRouting()` call sites become `feed.reroute()`; `applyPause()` yields through `feed.pause(_:)`; `stop()` calls `feed.stop()`. Remove `commands`, `applied`, `PipelineCommand`, `Conditions`, `router(_:_:)` and `applyRouting()` from CompositionRoot; `makeRouter` and `refreshStatus()` use `PipelineFeed.router`. Update the class's doc comment so the invariant it states points at the feed.
- `PipelineFeedTests` (`@Suite(.serialized, .timeLimit(.minutes(1)))`):
  - Keychain: `KeychainStore(service: "com.michaelrigart.skald.tests", account: "pipeline-feed-tests")`, written with a placeholder value that does not look like a key (such as `"pipeline-feed-test-value"`, so the push's secret scan stays quiet) in the suite's `init`, and deleted at the end of each case (`defer`), as `SettingsModelTests` does with its own account.
  - Settings: `Settings()` with `claudeTyping = true` (and Dutch ticked for Claude if `defaultClaudeLanguages` does not tick it), on a `SettingsStore` in a fresh temporary directory.
  - Conditions: `{ PipelineFeed.Conditions(apple: nil, thermalPaused: false, claudeKeyPresent: model.claudeKeyStored) }`, so the CI runner's Apple model state does not matter.
  - `LiveRouter(PipelineFeed.router(model.settings, conditions()))`; a recording `actor` conforming to `PipelineControl` whose `update(settings:)` records `(settings, await liveRouter.current)`, and which counts `start()`, `setPaused` and `resetClaude()`.
  - Each case: `#require(await liveRouter.current.typing(.nl, app: "com.apple.mail") == .claude)`, then the change, then `feed.stop()`, `await feed.drained()`, then the checks. Cases: `setApp("com.apple.mail", mode: .thisMacOnly)` (the last recorded update holds the override; its router's `typing(.nl, app: "com.apple.mail")` is not `.claude` and equals its `onDevice(.nl)`; `onRouted` fired); `setClaudeTyping(false)` (the last recorded router's `claudeTypingLanguages` is empty); a key change through the model's key API (`saveClaudeKey`, or the removal call) records one `resetClaude()`.
  - The source scan, a `@Test` inside the `PipelineFeedTests` suite (so `-only-testing:SkaldTests/PipelineFeedTests` runs it): walking `Skald/` as `LayeringTests` does, expect `onChange =` and `onClaudeKeyChange =` to appear only in `PipelineFeed.swift`, with a floor on the number of files scanned.
- [ ] Write `PipelineFeedTests.swift` first; regenerate; run it and see it fail to compile (no `PipelineFeed`).
- [ ] Write `PipelineFeed.swift` and move the code out of `CompositionRoot.swift`; regenerate; run `-only-testing:SkaldTests/PipelineFeedTests`, then the whole app suite (`SettingsModelTests` and `StatusTitleTests` must stay green).
- [ ] Revert checks, each run against `PipelineFeedTests`, then restored; record which case failed and its message. `PipelineFeed.swift` is not committed yet: copy it aside before each of checks 1–5 and copy it back after (never `git checkout` it, and never `git checkout` `CompositionRoot.swift`, which holds the task's uncommitted change):
  1. the change handler no longer calls `reroute()`;
  2. the consumer skips `liveRouter.set`;
  3. the consumer skips `pipeline.update(settings:)`;
  4. the key-change hook yields nothing;
  5. `reroute()` does not call `onRouted`;
  6. add a file-scope `private func probe(_ model: SettingsModel) { model.onChange = nil }` to `Skald/Onboarding.swift`, which this task does not touch, and restore it with `git checkout -- Skald/Onboarding.swift` (the source scan fails).
  Each must fail without hanging (the suite's one-minute limit is the backstop). After check 6, run `PipelineFeedTests` and the whole app suite once more and report those green runs.
- [ ] Check: `rg -n 'onChange =|onClaudeKeyChange =' Skald` shows only `PipelineFeed.swift`; `rg -n 'applyRouting|PipelineCommand|commands\.' Skald/CompositionRoot.swift` shows nothing.
- [ ] Report: the summary lines, the six revert results, the diff stat.

### Task 4: Paste duplicates

**Depends on:** Task 2 (same file). Runs alone: its mutations edit `PasteWriter.swift`, which every app and Platform suite compiles.
**Files:** `Packages/SkaldPlatform27/Tests/SkaldPlatform27Tests/PasteWriterRulesTests.swift`.
**Review:** task review (`sp-reviewer`): clipboard safety.

Tests are named below; the line numbers in brackets are the spec's, at the base, and shift once Task 2 and this task edit the file.

- [ ] First move `anEmptyReplacementFailsBeforeTheSnapshotAndStagesNothing`'s (233) `abortReason == "the replacement is empty"` assertion into the plan test `anAbortNamesAFixedKind` (258), as an extra case in its style.
- [ ] For each pair (plan test / writer test), apply the spec's merge rule (Duplicates):
  - Expected: cut the plan test. `anUnrestorableClipboardRefusesThePasteBeforeAnythingIsTouched` (75) / `anUnrestorableClipboardRefusesThePasteAndNothingIsTouched` (766); `aFieldOver20000UnitsIsUnsupportedWithNothingStaged` (84) / `aPasteIntoAFieldOver20000UnitsIsUnsupportedWithNothingStaged` (776); `aReplacementThatEqualsTheTextAtTheRangeFailsBeforeTheSnapshot` (216) / `aReplacementThatChangesNothingFailsWithNothingTouched` (833); `anEmptyReplacementFailsBeforeTheSnapshotAndStagesNothing` (233) / `anEmptyReplacementFailsWithNothingStaged` (822).
  - Cut the plan test where every check holds: `aFieldThatKeepsChangingFails` (240) / `aFieldThatKeepsChangingForTenSecondsFailsAndFreesTheApp` (844) and `aNotificationEverySecondForTenSecondsGivesUp` (487); `aWriteCancelledBetweenStagingAndThePasteRestoresTheClipboardAtOnce` (186) / `aWriteCancelledAfterStagingRestoresTheClipboardAndNeverPastes` (806); `theOriginalParagraphFirstAndTheExpectedOneHalfASecondLaterIsAConfirmedPaste` (138) / `thePasteIsConfirmedWhenTheExpectedParagraphAppearsHalfASecondAfterTheOriginal` (664).
  - Expected to stay (confirm by reading what only the plan test runs, and record it): `eachRecheckBeforeThePasteAbortsWithTheClipboardRestoredAndTheCaretRule` (102) / `aRecheckThatFailsBeforeThePasteRestoresTheClipboardAndTheSelection` (787); `anAppTurnedOffBeforeThePasteIsUnsupportedAndRestoresAStagedClipboard` (111) / `anAppTurnedOffAfterTheStageAbortsBeforeThePasteAndRestoresTheClipboard` (979). For a candidate cut, list each case and each assertion the plan test makes; for each, make one mutation in `PastePlan`/`PasteWriter` (in `Packages/SkaldPlatform27/Sources/SkaldPlatform27/Access/PasteWriter.swift`) that breaks what that assertion guards, run the Platform suite with the plan test already deleted, and see a kept test fail; restore. A writer test is never cut, and no test that asserts the real `NSPasteboard` is touched.
- [ ] Where a mutation fails no kept test: keep the plan test, or keep it trimmed to what only it catches (spec decision 2), and record the row as kept with that mutation.
- [ ] Check: the Platform suite passes; `git status --short` shows only the test file.
- [ ] Report, per row: the result (cut, trimmed or kept), and per mutation: file and line, the change in one line, the kept test that failed (or none).

### Task 5: Review duplicates

**Depends on:** Task 4 (runs alone after it: its mutations edit sources the app suite compiles). Runs alone.
**Files:** `SkaldTests/ReviewSessionTests.swift`.
**Review:** controller check.

- [ ] `aWriteThatIsNotConfirmedEndsTheMode` (225, six outcomes, against `ReviewModeTests.aWriteThatIsNotConfirmedEndsTheMode`, 157): cut to one representative outcome; keep its keys-freed and "Review ended" assertions. Mutation checks per the merge rule: for each outcome cut, a mutation in `ReviewMode` (`Packages/SkaldCore/Sources/SkaldCore/Issues/ReviewMode.swift`) that `ReviewModeTests` fails, and a driver-side mutation in `Skald/Overlay/ReviewSession.swift` that a kept `ReviewSessionTests` case fails. `ReviewSession` has no per-outcome code: `accepting` hands every outcome to `mode.finished` (line 139), so the driver-side mutation is to that shared handling (drop the `run(mode.finished(…))` call, or pass `.replaced` in place of the outcome), which is "the driver mishandling what that line observes" in the spec's merge rule. Do not add a branch for one outcome to manufacture a mutation.
- [ ] Session tests `withoutACleanWriteReturnCopies` (274), `anAcceptWaitsForTheRecheckThenShowsTheNextIssue` (169), `aRecheckThatFinishedBeforeTheOutcomeGoesOnAtOnce` (184), `theWaitRunningOutEndsTheModeAndFreesTheKeys` (201) and `aDismissHandsTheIssueOnAndShowsTheNextOne` (151), against `ReviewModeTests` `withoutACleanWriteAcceptCopiesAndStays` (177), `afterAConfirmedWriteTheModeWaitsForTheRecheckAndGoesOn` (61), `aRecheckThatFinishedBeforeTheWriteWasConfirmedIsUsedAtOnce` (86), `aRecheckThatNeverArrivesEndsTheModeAfterTheWait` (148) and `dismissMovesOn` (183): keep every session assertion (keys, announcements, copy, accept, what is shown); cut only an outcome line that passes both mutation checks.
- [ ] Check: the Core `ReviewModeTests` and the app's `ReviewSessionTests` pass; `git status --short` shows only the test file.
- [ ] Report as Task 4 does.

### Task 6: Scroll pairs and the no-window case

**Depends on:** Task 5 (runs alone after it, for the same reason). Runs alone.
**Files:** `SkaldTests/ScrollLagTests.swift`, `Packages/SkaldPlatform27/Tests/SkaldPlatform27Tests/TextAccessRulesTests.swift`.
**Review:** controller check.

- [ ] Read each scroll pair, `ScrollLagTests` `aScrollHidesAndTwoAgreeingReadsBringTheUnderlinesBack` (69) / `ScrollSettleTests.aScrollHidesAndAsksForARead` (15), `anUnmeasuredAppStaysHiddenWithNoTimerUntilAnEdit` (131) / `anUnmeasuredAppStaysHiddenUntilItIsRedrawn` (80), `aReadThatDiffersAfterTheShowHidesAgainAndKeepsReading` (143) / `aDifferingReadAfterShowingHidesAgainAndStartsOver` (55), `readsStopAfterTheBoundAndNothingIsLeftRunning` (158) / `readsStopAfterTheBound` (72), and apply the merge rule (core `ScrollSettle` in `Packages/SkaldCore/Sources/SkaldCore/Overlay/ScrollSettle.swift`, driver `Skald/Overlay/ScrollLag.swift`). Expected: few or no cuts.
- [ ] `TextAccessRulesTests.anAppWithNoWindowIsNotReportedUnreadable` (1301) against `anAppWithNoWindowIsNeverUnreadable` (1244) and `anAppWhoseRetriesRunOutIsReportedUnreadableUntilItGivesAnElement` (1276): cut only if a driver-side mutation of `hasWindows` fails a kept test; expected to stay. `theFocusRetryDecisionRetriesAtOneThreeSixAndTenSeconds` (687), `aFailedQueryAtActivationIsRetriedAtOneThreeSixAndTenSeconds` (700), `aFocusChangeCancelsThePendingRetries` (1041) and `aFrontmostChangeCancelsThePendingRetries` (1053) stay untouched.
- [ ] Check: the touched suites pass; `git status --short` shows only the task's files.
- [ ] Report as Task 4 does, including the rows kept and why.

## Final verification (controller, on the last commit)

- [ ] Full suites: Core, Platform, and App (the App command above, plus once team-signed without the three overrides if the certificate is present). Totals as passed/total.
- [ ] As CI does: the changelog unittest, `mise exec -- xcodegen generate`, the Release ad hoc build, `scripts/verify-app build/dd.noindex/Build/Products/Release/Skald.app`, the Debug ad hoc build, `scripts/tests/test-verify-app <Release> <Debug>`, then the App test step.
- [ ] `rg 'theCommandVKeyCodeIsAKeyOnTheKeyboard|func linksCore' Packages` prints nothing.
- [ ] `change-facts origin/feat/skald-v1...test/audit-top-actions`, against the spec's size (about 175 non-test lines).
- [ ] The PR body carries the ledger's records: Task 3's revert checks and, per duplicate row, its result and mutations (Done when 3 and 5).
- [ ] The PR's CI run shows the "Test the app" step's summary with every app test passed (Done when 1). If the Keychain suites fail there, spec decision 1 applies.
