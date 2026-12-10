# Review follow-ups Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the twelve findings of Codex's Skald v1 review that still hold on `main`, test first.

**Architecture:** Each task restores one invariant the spec names, with a test that fails on `main`
first. Tasks run one at a time: the SkaldCore, SkaldPlatform27 and app test targets each compile
as one unit, so two tasks in one target cannot build side by side.

**Tech Stack:** Swift 6, SwiftPM packages `SkaldCore` and `SkaldPlatform27`, the `Skald` app
target (XcodeGen), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-10-review-follow-ups-design.md` (signed 182e4bb). Read
its Design section for the task you run; the invariant there goes in the commit message.

## Global Constraints

- `SkaldCore` imports only Foundation and Observation; macOS APIs live in `SkaldPlatform27`; the
  app target may use AppKit and SwiftUI (AGENTS.md).
- Text offsets are UTF-16 code units (`TextRange`), never `Character` counts.
- Touch only `Packages/SkaldCore/`, `Packages/SkaldPlatform27/`, `Skald/`, `SkaldTests/`,
  `README.md`. No `CHANGELOG.md` entry (the fixed behaviour never shipped).
- No new dependency. No explanatory comments beyond the doc comments the code around uses.
- Every fix commit: imperative subject; a body line stating the invariant restored (from the
  spec); the trailer `Bug-introduced-by: 1b86d623d4872a64731cf7425305277f88f82071`. No agent
  attribution of any kind.
- Commands run outside the sandbox (SwiftPM's nested `sandbox-exec` and the Xcode build service
  fail inside it), each prefixed `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`:
  - Core: `swift test --package-path Packages/SkaldCore --filter <Suite or test>`
  - Platform: `swift test --package-path Packages/SkaldPlatform27 --filter <Suite or test>`
  - App: `mise exec -- xcodegen generate` once, then `xcodebuild test -project Skald.xcodeproj
    -scheme Skald -derivedDataPath build/dd.noindex -only-testing:SkaldTests/<Suite>
    CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= OTHER_CODE_SIGN_FLAGS=` (no `-quiet`)
- Run only the suites for what you changed, never the full suite; the controller runs it once.
- Do not commit; the controller commits each task.

## Review Focus

- A field whose app has no bundle id (`FieldID.unknownApp`) as the captured app in the panel: it
  has the default policy, never a stricter or looser one than an app with an id (Task 2 row).
- A clipboard with several items, only one of them concealed: nothing of any item is read (Task 1).
- Review mode's accept of a guess (`accept(alternative:)`) rather than the fix: the same pending
  write applies (Task 4 test uses the plain fix; the code path is shared, so no extra test).
- A focus change while a write is pending: the next snapshot is checked normally and the number
  does not rise (Task 4 row).
- A Studio URL with a trailing slash and no query still joins with one slash (Task 9 keeps the
  existing `urlJoining` rows passing).

---

### Task 1: Read no concealed clipboard item (7, 14)

**Depends on:** none
**Gate:** task review (privacy boundary)

**Files:**
- Modify: `Packages/SkaldPlatform27/Sources/SkaldPlatform27/Access/PasteboardSwap.swift:25-56`
- Modify: `Skald/Shared/Clipboard.swift:9-19`
- Test: `Packages/SkaldPlatform27/Tests/SkaldPlatform27Tests/PasteboardSwapTests.swift`

**Interfaces:**
- Produces: `PasteboardSwap.init(_ pasteboard: NSPasteboard = .general, read: (NSPasteboardItem,
  NSPasteboard.PasteboardType) -> Data? = { $0.data(forType: $1) })`;
  `public nonisolated static let neverReplayedTypes: Set<NSPasteboard.PasteboardType>` (the two
  types `org.nspasteboard.TransientType`, `org.nspasteboard.ConcealedType`, now public and typed).

- [ ] **Step 1: Write the failing test** `concealedOrTransientItemsAreNeverRead`, for each of the
  two markers: a private pasteboard holding two items, one ordinary (`.string` "plain") and one
  with the marker and `.string` "secret". Build `PasteboardSwap(pasteboard, read: counting)` where
  `counting` records every `(item, type)` it is asked for and returns `item.data(forType:)`.
  Expect: no recorded call for any type of the marked item; `!swap.canRestoreFaithfully`;
  `swap.stage(stagedText) == .unrestorable`; the pasteboard still holds "secret".
- [ ] **Step 2: Run it; expect FAIL** (the marked item's types are read).
- [ ] **Step 3: Implement.** In `init`, for each item check `item.types` against
  `neverReplayedTypes` first; a marked item is saved as concealed, with no data read; the others
  read through `read`. `canRestoreFaithfully` is false when any item is concealed. If any item
  is concealed, reading the others is unnecessary: read nothing at all.
- [ ] **Step 4:** `SystemClipboard.privateTypes` goes; `text(from:)` uses
  `PasteboardSwap.neverReplayedTypes`. `SystemClipboardTests` stay unchanged and pass.
- [ ] **Step 5: Run** Platform `PasteboardSwap` and App `SkaldTests/SystemClipboardTests`; PASS.

### Task 2: The panel's policy from both apps (16)

**Depends on:** none
**Gate:** task review (privacy boundary)

**Files:**
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Engines/EngineRouter.swift:46-72`
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Engines/PanelSession.swift:26,43,55,96,108,181`
- Modify: `Skald/CompositionRoot.swift:268-322`
- Test: `Packages/SkaldCore/Tests/SkaldCoreTests/EngineRouterTests.swift`,
  `Packages/SkaldCore/Tests/SkaldCoreTests/PanelSessionTests.swift`

**Interfaces:**
- Produces: `public struct PanelApps: Sendable, Equatable { public let frontmost: String?;
  public let captured: String?; public init(frontmost: String?, captured: String?) }` in
  `EngineRouter.swift`; `EngineRouter.panelApp(_ apps: PanelApps) -> String?`: the captured app
  if it is `.thisMacOnly`, else the frontmost app if it is, else `captured ?? frontmost`.
  `PanelSession.init(..., apps: PanelApps, ...)` replaces `app: String?`.

- [ ] **Step 1: Write the failing tests.** `EngineRouterTests.thePanelAppIsTheStricterOfTheTwo`
  with arguments over (frontmost mode, captured mode) in {On, This Mac only, nil app} each, plus
  a captured `FieldID.unknownApp`: expect `router.pickerEngines(app: router.panelApp(apps))` is
  `[.thisMac]` exactly when either app is This Mac only. `PanelSessionTests.
  aSessionWhoseFrontmostAppIsKeptOnThisMacMidRunSendsNothingMore`: like
  `anAppKeptOnThisMacWhileARunIsUnderWaySendsNothingMore`, with the Rig's apps
  `PanelApps(frontmost: chat, captured: notes)`, set `chat` to This Mac only while the gated
  request waits: expect `.unavailable(.claude, .keptOnThisMac, alternatives: [.thisMac])` and one
  request. A second case sets `notes` instead, same outcome.
- [ ] **Step 2: Run; expect FAIL** (no `PanelApps`; compile failure counts).
- [ ] **Step 3: Implement** `PanelApps` and `panelApp`. `PanelSession` stores `apps` and, at each
  of its three router calls, asks `router.current` for `panelApp(apps)` and passes that app.
  The Rig in `PanelSessionTests` takes `apps:` (its existing `app:` callers become
  `PanelApps(frontmost: app, captured: nil)`).
- [ ] **Step 4: Wire `panelHotkeyPressed`.** `let apps = PanelApps(frontmost:
  source?.bundleIdentifier, captured: capture?.field.app)`; `let app = router.panelApp(apps)`
  for `pickerEngines`, `panelDefault` and the notice; `PanelSession(apps: apps)`. The notice
  shows when `settings.mode(app: app) == .thisMacOnly` and names that app: `source.localizedName`
  when `app` is the frontmost one, else the name from
  `NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.localizedName`,
  else `app`.
- [ ] **Step 5: Run** Core `EngineRouterTests` and `PanelSessionTests`, and build the app
  (`xcodebuild ... build`); PASS.

### Task 3: The scroll probe posts only to its field (21)

**Depends on:** none
**Gate:** task review (input posted to another app)

**Files:**
- Modify: `Packages/SkaldPlatform27/Sources/SkaldPlatform27/Probe/ScrollLagProbe.swift`
- Test: `Packages/SkaldPlatform27/Tests/SkaldPlatform27Tests/ScrollLagTraceTests.swift`

**Interfaces:**
- Produces (inside `#if DEBUG`): `enum ScrollDriveCheck { static let maxDepth = 10; static func
  onTarget<Element: Equatable>(frontmostPID: pid_t?, drivePID: pid_t, hitChain: [Element],
  field: Element) -> Bool }`: true only when `frontmostPID == drivePID` and the first
  `maxDepth + 1` entries of `hitChain` (the hit-tested element, then its `AXParent`s) contain
  `field`.

- [ ] **Step 1: Write the failing test** `theDriveStaysOnItsField` with rows (elements as
  `String`): frontmost pid differs → false; chain `["field"]` → true; chain `["text", "field"]`
  → true; chain of 11 others then `"field"` → false; chain `["other window", "app"]` (same pid)
  → false; empty chain → false.
- [ ] **Step 2: Run; expect FAIL** (no `ScrollDriveCheck`).
- [ ] **Step 3: Implement.** `ScrollTarget` keeps the drive's `pid` and its field `AXElement`.
  A `ScrollTarget` method, called on `AXQueue`, builds the hit chain with
  `AXUIElementCopyElementAtPosition` on the system-wide element at the point and up to
  `maxDepth` `kAXParentAttribute` steps, and answers `ScrollDriveCheck.onTarget` with
  `AXElement.focusedApplicationPID()`, comparing elements with `CFEqual`. `drive()` asks it
  before the click and before each gesture; on false it logs `scroll probe: the drive left its
  field; stopped` on `PlatformLog.probe` and returns.
- [ ] **Step 4: Run** Platform `ScrollLagTraceTests`; PASS.

### Task 4: Review mode waits for the written paragraph (22, 23)

**Depends on:** none
**Gate:** controller check

**Files:**
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Pipeline/CheckPipeline.swift` (`IssueSnapshot`,
  `accept`, `apply(.revalidate)`, `receive(.focused)`, `publish`)
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Issues/ReviewMode.swift`
- Modify: `Skald/Overlay/ReviewSession.swift:78-84`, `Skald/Overlay/OverlayController.swift:162-171`
- Test: `Packages/SkaldCore/Tests/SkaldCoreTests/CheckPipelineTests.swift`,
  `Packages/SkaldCore/Tests/SkaldCoreTests/ReviewModeTests.swift`

**Interfaces:**
- Produces: `public struct WriteRecheck: Sendable, Equatable { public let number: Int; public
  let rechecked: Bool; public static let none = WriteRecheck(number: 0, rechecked: true) }`;
  `IssueSnapshot.write: WriteRecheck`, init parameter `write: WriteRecheck = .none`;
  `ReviewMode.issuesChanged(_ issues: [Issue], checked: Bool, write: WriteRecheck) -> [Effect]`;
  `ReviewSession.snapshot(_:checked:write:sameField:)`.

- [ ] **Step 1: Write the failing pipeline tests** in `CheckPipelineTests`, with
  `Rig(makeSettings(model: false), guesses: tehGuesses)`:
  `aWriteAwayFromTheCaretIsCheckedOnlyOnceItsParagraphIs`: text `"I saw teh logs again
  today.\nWe found teh logs and teh file."`, caret 3; `check()`; accept the second paragraph's
  first issue; `access.set` the text with that fix applied, caret 3; `spelling.hold` the written
  paragraph; `pass()`; `spelling.waitForCalls(of: written, 1)`. Expect `lastPublished.checked ==
  false` and `lastPublished.write == .none`. Release, drain: `checked == true`, `write ==
  WriteRecheck(number: 1, rechecked: true)`, the remaining "teh" visible.
  `aWriteNoReadCanShowEndsNotRechecked`: a field over the read limit (filler as in
  `IssueTrackerTests` line 292), a checked paragraph far after the caret's window, accept its
  issue, set the text, `pass()`: `write == WriteRecheck(number: 1, rechecked: false)` and no
  issue of that paragraph is visible. Same outcome for a write whose paragraph no longer starts
  at its offset, and for a read window that ends exactly at the written offset.
  `aFocusChangeDropsAPendingWrite`: accept, then focus field B before the read: B's snapshot is
  checked once B is, and `write == .none`.
- [ ] **Step 2: Write the failing review tests** in `ReviewModeTests`:
  `aWriteAndItsRecheckMergedIntoOneSnapshotStillAdvance`: show, accept, then one
  `issuesChanged(next, checked: true, write: WriteRecheck(number: 1, rechecked: true))`, then
  `finished(.replaced)`: shows the nearest of `next`. `aWriteNotRecheckedClosesTheMode`: the
  same with `rechecked: false`: `finished(.replaced)` returns `[.close]`; and in `.awaiting`
  such a snapshot returns `[.close]`. Existing `issuesChanged(_, checked:)` callers pass
  `write: .none` and keep their assertions.
- [ ] **Step 3: Run Core `CheckPipelineTests` and `ReviewModeTests`; expect FAIL.**
- [ ] **Step 4: Implement the pipeline side.** A `PendingWrite` (field, the written paragraph's
  field offset `issue.parent.range.location`, the written key, the chunk keys once found). On a
  `.replaced` accept: record it and call `receive(.edited(field))`, which dooms reads in flight
  and arms a read. At the first `.revalidate` of that field after it: if `latest.paragraphs` has
  a paragraph whose `range.location` equals the offset, store its chunk keys; otherwise remove
  every issue keyed to the written paragraph (any chunk) and finish it not rechecked. In
  `publish`: with keys stored, finish it rechecked once `tracker.hasResults(for: keys, in:)` and
  no spelling or model job holds one of them. Finishing raises `write.number` by one with its
  outcome. `checked` is also false while a write is pending. `receive(.focused)` drops it.
- [ ] **Step 5: Implement the review side.** `ReviewMode` keeps the last `write` it saw and the
  number at accept; `suspended` and its comment go. In `.applying`, a checked snapshot with a
  higher number stores its outcome (the issues if rechecked, else a close); `finished(.replaced)`
  uses it. In `.awaiting`, such a snapshot shows the nearest issue if rechecked, else closes.
  `ReviewSession.snapshot` and `OverlayController.received` pass `new.write` through, and the
  overlay's comment about the 8 s fallback says the recheck now survives coalescing.
- [ ] **Step 6: Run** Core `CheckPipelineTests`, `ReviewModeTests`, `IssueTrackerTests`, and App
  `SkaldTests/ReviewSessionTests`; PASS.

### Task 5: Out-of-window issues after a length change (2)

**Depends on:** none
**Gate:** controller check

**Files:**
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Text/FieldSnapshot.swift:102-113` (`isGone`)
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Issues/IssueTracker.swift:42-87`
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Scheduler/CheckScheduler.swift:184-190`
- Test: `Packages/SkaldCore/Tests/SkaldCoreTests/IssueTrackerTests.swift`

**Interfaces:**
- Produces: `ParagraphKeys.isGone(_ key: ParagraphKey, in s: FieldSnapshot, previousLength:
  Int?) -> Bool`: as today, and also true for a `.location` key outside the window when
  `previousLength` is non-nil and differs from `s.totalLength`.

- [ ] **Step 1: Write the failing test** `anOutOfWindowIssueIsDroppedWhenTheFieldsLengthChanges`
  as the triage gave it: the filler field of the test at line 292, an issue set from a window at
  the field's end, then `revalidate` of `"X\n" + full` read from a window at the start: expect
  `tracker.visible(in: field).isEmpty` and the returned dropped keys equal `[lastKey]`. The
  existing `issuesOutsideTheWindowSurviveUntilTheWindowReturns` (same length) keeps passing.
- [ ] **Step 2: Run Core `IssueTrackerTests`; expect FAIL.**
- [ ] **Step 3: Implement.** `IssueTracker` and `CheckScheduler` each keep `[FieldID: Int]`, the
  total length at their last revalidate or check of the field, pass it as `previousLength`, then
  store the new one. `clear()` and the scheduler's `forgetEverything()` empty it.
- [ ] **Step 4: Run** Core `IssueTrackerTests`, `CheckSchedulerTests`, `CheckPipelineTests`; PASS.

### Task 6: A failure under an earlier Claude key never counts (18)

**Depends on:** Task 4 (both edit `CheckPipeline.swift`)
**Gate:** controller check

**Files:**
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Pipeline/CheckPipeline.swift` (`resetClaude`,
  the `.claude` branch of the model check, about lines 205 and 495-525)
- Test: `Packages/SkaldCore/Tests/SkaldCoreTests/ClaudeTypingTests.swift`

**Interfaces:**
- Produces: a private `claudeKeyGeneration: Int`, raised by `resetClaude()`.

- [ ] **Step 1: Write the failing test** `aRejectionOfTheOldKeyAfterAResetCountsForNothing`: a
  Claude-routed Dutch paragraph whose engine is gated; once the request is sent, call
  `pipeline.resetClaude()` directly (no settings update), then open the gate with
  `.failure(.unavailable(.claudeKeyRejected))`. Expect `lastClaudeStatus.trouble == nil` and that
  the next Dutch paragraph is asked of Claude.
- [ ] **Step 2: Run Core `ClaudeTypingTests`; expect FAIL.**
- [ ] **Step 3: Implement.** Capture `claudeKeyGeneration` before `ask`; after it, record
  `backoff.succeeded()` or `backoff.failed(...)` and update the status only when it is unchanged;
  otherwise return `.dropped`.
- [ ] **Step 4: Run** Core `ClaudeTypingTests` and `CheckPipelineTests`; PASS.

### Task 7: An open card keeps only current alternatives (24)

**Depends on:** none
**Gate:** controller check

**Files:**
- Modify: `Skald/Overlay/CardOutcome.swift:98,266-273`
- Modify: `Skald/Overlay/OverlayController.swift:163-164`
- Test: `SkaldTests/CardOutcomeTests.swift`

**Interfaces:**
- Produces: `IssueCardModel.received(_ issues: [Issue], in field: FieldID?) -> Bool`: the result
  of `survives(visible:in:)` for those issues' ids; when the card is `.ready` and an issue has
  its id, `alternatives` becomes that issue's (`private(set) var`).

- [ ] **Step 1: Write the failing test** `anOpenCardDropsAWithdrawnAlternative`: a read-only card
  for `spelling(guesses: ["the", "ten", "tea"])`; `received([the same issue with alternatives
  ["ten"] only], in: field)` returns true; `alternatives == ["ten"]`; `copy(alternative: "tea")`
  writes nothing. A writable card refuses `accept(alternative: "tea")` the same way.
- [ ] **Step 2: Run App `SkaldTests/CardOutcomeTests`; expect FAIL** (no `received`).
- [ ] **Step 3: Implement** `received`; the overlay's `cards.retain` calls it with
  `snapshot.issues`. Build the issue with fewer alternatives in the test via the same helper the
  file uses, or `Issue.keepingAlternatives`.
- [ ] **Step 4: Run** App `SkaldTests/CardOutcomeTests`; PASS.

### Task 8: A late paste notice still restores the clipboard (13)

**Depends on:** none
**Gate:** controller check

**Files:**
- Modify: `Packages/SkaldPlatform27/Sources/SkaldPlatform27/Access/PasteWriter.swift:368-372`
- Test: `Packages/SkaldPlatform27/Tests/SkaldPlatform27Tests/PasteWriterRulesTests.swift`

- [ ] **Step 1: Write the failing test** `aPasteNoticeBeforeTheRestoreIsRegisteredStillRestores`:
  give `FakeTarget` an async `onRead` hook. Its read answers `.other` until the hook has run once;
  the hook calls `await paste.fieldChanged(field)` (returns nil then) and switches the answer to
  `.expected`. Run the existing unconfirmed-write flow on `TestClock`: expect the outcome
  unconfirmed and the pasteboard holding the original content again.
- [ ] **Step 2: Run Platform `PasteWriterRulesTests`; expect FAIL** (the staged fix stays).
- [ ] **Step 3: Implement.** In `.awaitProof`, after registering the pending restore, `await
  fieldChanged(field)` once.
- [ ] **Step 4: Run** Platform `PasteWriterRulesTests`; PASS.

### Task 9: A Studio URL with a query or fragment is not configured (8)

**Depends on:** none
**Gate:** controller check

**Files:**
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Settings/Settings.swift:53-58`
- Test: `Packages/SkaldCore/Tests/SkaldCoreTests/SettingsStoreTests.swift` (where `isConfigured`
  is tested)

- [ ] **Step 1: Write the failing test** `aStudioURLWithAQueryOrFragmentIsNotConfigured`:
  `http://studio.local:11434?x=1`, `https://studio.local/proxy#local` → `!isConfigured`;
  `http://studio.local:11434/` → configured.
- [ ] **Step 2: Run; expect FAIL.**
- [ ] **Step 3: Implement:** `isConfigured` also requires `url.query == nil && url.fragment ==
  nil`.
- [ ] **Step 4: Run** Core `SettingsStoreTests` and `StudioEngineTests`; PASS.

### Task 10: An empty eval set is a usage error (9)

**Depends on:** none
**Gate:** controller check

**Files:**
- Modify: `Packages/SkaldPlatform27/Sources/SkaldPlatform27/Eval/EvalInputs.swift`
- Modify: `Packages/SkaldPlatform27/Sources/skald-eval/main.swift:35-40`
- Test: `Packages/SkaldPlatform27/Tests/SkaldPlatform27Tests/EvalOutputFilesTests.swift`

**Interfaces:**
- Produces: `public enum EvalSet { public static func requireCases(_ cases: [EvalCase], path:
  String) throws(EvalUsageError) }`, message `no cases in <path>`.

- [ ] **Step 1: Write the failing test** `anEmptySetIsAUsageError`: an empty file and a
  whitespace-only file each load to `[]` and `requireCases` throws
  `EvalUsageError(message: "no cases in <path>")`; one case passes.
- [ ] **Step 2: Run; expect FAIL.**
- [ ] **Step 3: Implement**, and call it in `main.swift` after loading, `stop(error.message)` on
  throw (exit 2).
- [ ] **Step 4: Run** Platform `EvalOutputFilesTests`; PASS.

### Task 11: The README's summary line (20)

**Depends on:** none
**Gate:** controller check

**Files:**
- Modify: `README.md:3-5`

- [ ] **Step 1:** The summary sentence says Skald checks on your Mac unless you turn on Claude for
  Dutch and French. Keep the paragraph's other wording.
- [ ] **Step 2:** `rg -n 'runs on your Mac' README.md` finds no unqualified claim.

## After the last task

- The controller runs the full suite (Core, Platform, App, script tests) and actionlint, then
  the Debug build check below, then the final whole-branch review.
- Debug build check (the `run` step): `xcodebuild -project Skald.xcodeproj -scheme Skald
  -configuration Debug -derivedDataPath build/dd.noindex CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
  -quiet build` succeeds. Running the app needs Michael's Accessibility grant, so the scroll
  probe check (spec Done when 4) is his, in the PR's Check by hand.
- The last commit sets the spec's `**Status:** Implemented` with the PR.
