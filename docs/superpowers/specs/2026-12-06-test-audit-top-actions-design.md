# Acting on the test audit's top actions — design

**Date:** 2026-12-06
**Status:** Implemented — PR #5
**Sign-off:** Michael, 2026-12-06: "I follow your recommendations" (every interview recommendation, and the Claude spec review in Codex's place, as recorded under "Decisions made without you").
**Branch:** `test/audit-top-actions`, stacked on `feat/skald-v1` (pull request #1)
**Size:** about 175 lines of non-test code (added plus deleted): a new `Skald/PipelineFeed.swift` (about 95, with the conditions and router rule it takes over), `Skald/CompositionRoot.swift` (about 55 removed, 15 added), the CI step (about 3, and about 8 more if Decision 1 needs the temporary keychain). Tests: about 60 to 90 lines removed, depending on what the merge rule cuts, and 130 added. Estimated from the files named under Design; CompositionRoot's routing, conditions and command code is about 55 lines today.

## Mandate
- **Goal.** Make the app target's tests a CI gate, add a runnable check that a settings change re-routes the live pipeline, and remove the audit's two cannot-fail tests and the core/driver duplicates it confirmed, without weakening any clipboard-safety guard.
- **Done when.**
  1. `.github/workflows/ci.yml` runs `xcodebuild test … -only-testing:SkaldTests` signed ad hoc with no test skipped, and the PR's CI log shows its Swift Testing summary line with every app test passed.
  2. `AGENTS.md` Commands names the app-test command, team-signed and ad hoc.
  3. `PipelineFeedTests` fails under each of five reverts, recorded in the PR: no reroute after a settings change; no `liveRouter.set` in the consumer; no `pipeline.update` in it; no `.claudeKeyChanged` on a key change; no `onRouted` after a reroute.
  4. `rg 'theCommandVKeyCodeIsAKeyOnTheKeyboard|func linksCore' Packages` finds nothing.
  5. Every row under "Duplicates" is resolved by the merge rule, each cut with its mutation checks recorded in the PR; no test that asserts the real `NSPasteboard` is removed.
  6. Core, Platform and App suites pass in full on the final commit, and the Release ad hoc build passes `scripts/verify-app`.
- **May touch.** `michaelrigart/skald` only: `.github/workflows/ci.yml`, `AGENTS.md`, `Skald/CompositionRoot.swift`, a new `Skald/PipelineFeed.swift`, `SkaldTests/`, `Packages/SkaldPlatform27/Tests/`, `Packages/SkaldCore/Tests/`, `docs/superpowers/`. Not `project.yml`, `scripts/`, the packages' `Sources/`, or any other app source file.
- **Increments.** One.
- **Dependencies.** None.
- **Pre-authorised actions.** None.
- **Decisions I expect to make without you.**
  1. The Keychain-backed tests fail on the CI runner: the CI step first creates, unlocks and sets as default a temporary keychain (`security create-keychain`, `list-keychains -s`, `default-keychain -s`, `unlock-keychain`, `set-keychain-settings`) on the ephemeral runner. No test is skipped (the distribution spec: a machine-dependent test is a defect to fix so it passes there).
  2. A kept test does not fail on one of a cut's mutations: keep the cut test, or keep it trimmed to what only it catches; the PR lists the row as kept, with the mutation that showed it.
  3. Moving the routing code shows that the order of CompositionRoot's other settings effects matters: keep today's order exactly and say so in the PR.
  4. Codex is still out of usage at pre-merge: the Claude whole-range review stands in, the PR opens marked `[no Codex review]`, and the pre-merge review is retried hourly for up to 24 hours.
  5. Pull request #1 changes under this branch: rebase onto it and rerun the affected suites.

## Why

A read-only test audit (2026-11-28) found four things this change acts on. Every line number below was checked again on `origin/feat/skald-v1` at d34b894.

1. **The app tests never run in CI.** `ci.yml` runs `swift test` for SkaldCore and SkaldPlatform27 and builds the app, but has no `xcodebuild test` step, and AGENTS.md gives no app-test command. The 220 tests in `SkaldTests`, among them the check that the Claude key goes only to the Keychain, the layering rule and the tests that free Return, Delete and Esc after review, run only when an agent remembers.
2. **No test covers re-routing.** Turning Claude typing off, unticking a language or keeping an app on this Mac reaches the pipeline only through `CompositionRoot.settingsChanged` → `applyRouting` → `.route` → `liveRouter.set` and `pipeline.update(settings:)`. The test host builds no `CompositionRoot` (deliberately), and the pipeline tests call `update` directly, so a refactor that dropped any link would keep every test green while Mail's Dutch paragraphs kept going to Claude.
3. **Two tests cannot fail.** `PasteWriterRulesTests.theCommandVKeyCodeIsAKeyOnTheKeyboard` (line 802) asserts `< 128` on a value that is below 128 on every path; `aConfirmedPasteRestoresTheClipboardAndPutsTheCaretBack` already runs `CommandV.keyCode()`. Platform `SmokeTests.linksCore` re-checks a Core constant that Core's `SmokeTests.bundleIdentifier` pins exactly; a broken link fails the build of every Platform test file.
4. **The same branch is asserted on the pure core and again through its driver.** Every change to the paste plan's steps or the review mode's outcomes has to be made twice.

## Design

### The CI step and the command

Run locally on 2026-12-06: the app tests signed ad hoc as the CI builds are (`CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=`) fail before any test runs, because `project.yml` forces Hardened Runtime through `OTHER_CODE_SIGN_FLAGS: --options=runtime`, and library validation then refuses the ad hoc test bundle ("mapping process and mapped file (non-platform) have different Team IDs"). Adding `OTHER_CODE_SIGN_FLAGS=` to the test command alone fixes it: 220 tests in 19 suites passed in 4.3 s, the Keychain suites included.

- CI gets one step after "Test the verifier", so the Debug app that step checks is built before the test command re-signs it:
  `xcodebuild test -project Skald.xcodeproj -scheme Skald -derivedDataPath build/dd.noindex -only-testing:SkaldTests CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= OTHER_CODE_SIGN_FLAGS=`
  It runs without `-quiet`: with it, xcodebuild prints none of Swift Testing's output, the summary line Done when 1 reads included (seen in the local run).
- `project.yml` stays as it is: the Release and Debug builds keep the flag `scripts/verify-app` requires.
- The step is Skald's alone because Skald is the only one of the menu bar apps with an app test target; that is a difference of app shape, which the apps' shared CI allows.
- AGENTS.md Commands gets "App tests: `xcodebuild test -project Skald.xcodeproj -scheme Skald -derivedDataPath build/dd.noindex -only-testing:SkaldTests` (no `-quiet`, which hides the test summary); ad hoc, add `CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= OTHER_CODE_SIGN_FLAGS=`", next to the Core and Platform lines, and the ad hoc bullet says why the test command needs the third override.

### The routing check

One type owns the invariant that CompositionRoot's header comment states today ("every settings save, thermal change and app activation sets a fresh router on `liveRouter`, then hands the settings to the pipeline, in that order"), and the rule that turns settings and conditions into a router:

```swift
/// Keeps the pipeline in step with the settings ...
final class PipelineFeed {
    struct Conditions { let apple: UnavailableReason?; let thermalPaused: Bool; let claudeKeyPresent: Bool }
    static func router(_ settings: Settings, _ conditions: Conditions) -> EngineRouter

    init(model: SettingsModel, liveRouter: LiveRouter, pipeline: some PipelineControl,
         conditions: @escaping () -> Conditions)
    var onSettingsChange: ((_ settings: Settings, _ previous: Settings) -> Void)?
    var onRouted: ((Conditions, EngineRouter) -> Void)?
    func reroute()
    func pause(_ paused: Bool)
    func stop()             // finishes the stream; CompositionRoot.stop() is synchronous
    func drained() async    // awaits the consumer task, for tests
}

protocol PipelineControl: Sendable {
    func start() async
    func update(settings: Settings) async
    func setPaused(_ paused: Bool) async
    func resetClaude() async
}
extension CheckPipeline: PipelineControl {}
```

- `PipelineFeed` attaches `model.onChange` and `model.onClaudeKeyChange` itself. On a settings change it calls `onSettingsChange` (CompositionRoot's other effects: app switches, login item, pause, hotkeys, in today's order) and then reroutes.
- `reroute()` is today's `applyRouting`: read the conditions, set `model.appleUnavailable` and `model.thermalPaused`, build the router, yield `.route`, then call `onRouted`, which CompositionRoot points at its `refreshStatus(conditions, router)`, so the menu bar title follows every settings change as it does today. CompositionRoot calls `reroute()` where it calls `applyRouting()` today: at the end of `start()`, on activation, on thermal change and on trust.
- `Conditions` and `router(_:_:)` move from CompositionRoot into the feed; `CompositionRoot.init` and `makeRouter` use them, so the rule exists once.
- The command stream, its consumer task (beginning with `await pipeline.start()`, so `start` still runs before any command) and `PipelineCommand` move into `PipelineFeed`; `stop()` finishes the stream and stays synchronous, since `applicationWillTerminate` calls `CompositionRoot.stop()`; `drained()` awaits the stored consumer task.
- **Only the feed binds the model.** `SettingsModel.onChange` is a single closure slot, so a second assignment would silently replace the feed's. `PipelineFeedTests` scans `Skald/` as `LayeringTests` does and expects `onChange =` and `onClaudeKeyChange =` to be assigned only in `PipelineFeed.swift`.
- `PipelineFeedTests` (app target, `@Suite(.serialized, .timeLimit(.minutes(1)))`, since its cases share a Keychain account) drives a real `SettingsModel` on a temporary directory with its own Keychain account (`pipeline-feed-tests`, written with a key before the model is made, so Claude typing starts on), a real `LiveRouter` and a recording `PipelineControl` that reads `await liveRouter.current` inside `update(settings:)`, so "after the router was set" is what it records. Each case makes its change, then calls `feed.stop()` and awaits `feed.drained()`, and only then checks the recorded calls: a missing call fails the test instead of hanging it. Each case first `#require`s that the starting router sends Mail's Dutch to Claude, so a missing key fails rather than passes.
  - `model.setApp("com.apple.mail", mode: .thisMacOnly)` → the recorded `update` holds the override, and the router it saw routes `typing(.nl, app: "com.apple.mail")` on-device; `onRouted` fired.
  - `model.setClaudeTyping(false)` → the router seen has no Claude typing languages.
  - A key change reaches `resetClaude()`.
- Rejected: a pure function from old and new settings to commands (it would leave the command handler's `liveRouter.set` and `pipeline.update`, and CompositionRoot's call to it, untested); an end-to-end check in the running app (it needs the Accessibility grant, which the CI runner does not have).

### Duplicates

**Merge rule.** A branch outcome is tested on the pure core (`PastePlan`, `ReviewMode`, `ScrollSettle`, the focus retry decision). A driver test keeps only what the core cannot show: wiring, async races, and, for clipboard safety, the real `NSPasteboard`. A cut is made only when, for each case and each assertion the cut test makes, a mutation of the code it guards fails a kept test; a cut driver-side assertion also needs a driver-side mutation (the driver mishandling what that line observes) that a kept test fails. Each mutation is run and reverted, and the PR records them per cut. Plan tests that cover paths `FakeTarget` cannot script stay. Paste is the exception the audit names: where a writer test asserts the real pasteboard, it is kept, and the plan-level twin is the one cut (when every mutation check holds).

| Row (today's lines) | Expected result |
|---|---|
| `PasteWriterRulesTests` plan 75 / writer 766, 84 / 776, 216 / 833, 233 / 822 (the four preconditions) | Cut the plan tests; 233's `abortReason == "the replacement is empty"` (private to `PastePlan`, so no writer test can see it) moves into the plan test `anAbortNamesAFixedKind` (258) first |
| `PasteWriterRulesTests` plan 240 / writer 844 and 487; 186 / 806; 138 / 664 | Cut the plan test where every mutation check holds; the writer tests stay |
| `PasteWriterRulesTests` 102 / 787, 111 / 979 | Expected to stay: in the recheck phase 102 alone runs `.selectionMoved` and `.otherField`; 111 alone runs `selection: .refused(.turnedOff)`, which `FakeTarget` cannot script |
| `ReviewSessionTests.aWriteThatIsNotConfirmedEndsTheMode` (225, six outcomes) vs `ReviewModeTests` (157) | Cut to one representative outcome; keys freed and "Review ended" stay |
| `ReviewSessionTests` 274, 169, 184, 201, 151 vs `ReviewModeTests` 177, 61, 86, 148, 183 | Keep the session assertions (keys, announcements, copy, accept, what is shown); cut only outcome lines that pass both mutation checks |
| `ScrollLagTests` 69, 131, 143, 158 vs `ScrollSettleTests` 15, 80, 55, 72 | Read each pair; the audit's second reviewer found mostly glue the core cannot show, so few or no cuts |
| `TextAccessRulesTests` 1301 (no-window app) vs 1244 and 1276 | Cut only if a driver-side mutation of `hasWindows` fails a kept test; expected to stay |
| `TextAccessRulesTests` 687, 700, 1041, 1053 | Keep: 687 is the pure retry table, the only check of `afterAttempts: 5 → nil` (without it 700 hangs rather than fails); 700 is the loop's wiring; 1041 and 1053 are the only checks that `FocusDriver` runs `.cancelRetries` |

The audit's "about 30" counted candidates; the rows above are what its findings and refutations leave, and the merge rule may keep more of them.

## Not in this change

- The audit's other top actions: structural assertions in place of pinned sentences (status, menu, card, panel, review), fewer verbatim prompt pins, constant pins (`MarkerRetryTests`, `ReviewKeysTests`, `URLSessionTransportTests`, `ClaudeTypingLogTests`), per-suite durations, tags for the probe and eval tests, and the `FormattingFingerprint` flake.
- The release dry-run suite in CI (the audit's finding 10). A parallel change proposes it for Hulder; under the apps' shared CI it would go to every app's CI together, as one change.

## Testing

- `PipelineFeedTests` is the new test; the five revert checks in Done when 3 prove it, and its source scan is proven by adding an `onChange =` assignment elsewhere in `Skald/` and seeing it fail.
- Each cut's mutation checks are its proof that coverage holds.
- Full Core, Platform and App suites on the final commit; the CI run on the PR is the proof for Done when 1.

## Decisions made without you

1. **The spec review ran without Codex.** Codex was out of usage (review `xr-1796540781-86d67789`, recorded unavailable). Options: wait until it is back on 2026-12-10, or have a cold Claude architect review stand in. Taken: the Claude review, four rounds, approved in round 4. Michael confirms or overrules this at sign-off; reverse it by waiting for Codex's spec review (back 2026-12-10) before signing, or running it before the merge.
2. **The plan review ran without Codex.** Codex was still out of usage at the plan checkpoint (review `xr-1796580050-b3a90d50`, recorded unavailable). Options: wait until 2026-12-10, or have a cold Claude architect review stand in, as the cross-review rules provide. Taken: the Claude review, so the run goes on; the plan's tasks are read again in full by the final review and by Codex's pre-merge review when it runs. Reverse it by having Codex review the plan (`docs/superpowers/plans/2026-12-06-test-audit-top-actions.md`) once it is back and fixing what it finds on this branch.
