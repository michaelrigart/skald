# Review follow-ups Implementation Plan

**Status:** Implemented ([PR #6](https://github.com/michaelrigart/skald/pull/6) and [PR #7](https://github.com/michaelrigart/skald/pull/7)). Completed: do not run this plan again.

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

> Superseded in part by the pre-merge review: the panel's reader now reads only the items it
> checked, at one change count, with new `SystemClipboardTests` rows (spec, Design 7/14).

**Depends on:** none
**Gate:** task review (privacy boundary)

**Files:**
- Modify: `Packages/SkaldPlatform27/Sources/SkaldPlatform27/Access/PasteboardSwap.swift:25-56`
- Modify: `Skald/Shared/Clipboard.swift:9-19`
- Test: `Packages/SkaldPlatform27/Tests/SkaldPlatform27Tests/PasteboardSwapTests.swift`

**Interfaces:**
- Produces: `PasteboardSwap.init(_ pasteboard: NSPasteboard = .general, read: (NSPasteboardItem,
  NSPasteboard.PasteboardType) -> Data? = { $0.data(forType: $1) })`; and, because
  `PasteboardSwap` is internal, a public `public enum ClipboardMarkers { public static let
  neverReplayed: Set<NSPasteboard.PasteboardType> }` in `PasteboardSwap.swift` (the two types
  `org.nspasteboard.TransientType`, `org.nspasteboard.ConcealedType`), which replaces
  `PasteboardSwap.neverReplayedTypes`.

- [ ] **Step 1: Write the failing test** `concealedOrTransientItemsAreNeverRead`, for each of the
  two markers: a private pasteboard holding two items, first an ordinary one (`.string`
  "plain"), then one with the marker and `.string` "secret". Build `PasteboardSwap(pasteboard,
  read: counting)` where `counting` records every `(item, type)` it is asked for and returns
  `item.data(forType:)`. Expect: the counting log is empty (no item is read at all);
  `!swap.canRestoreFaithfully`; `swap.stage(stagedText) == .unrestorable`; the pasteboard still
  holds "secret".
- [ ] **Step 2: Run it; expect FAIL** (items are read before the check).
- [ ] **Step 3: Implement.** In `init`, check every item's `types` against
  `ClipboardMarkers.neverReplayed` first. If any item carries one, save nothing and read
  nothing: the swap is concealed and `canRestoreFaithfully` is false. Otherwise read each item
  through `read`, as today.
- [ ] **Step 4:** `SystemClipboard.privateTypes` goes; `Clipboard.swift` imports `SkaldPlatform27`
  and `text(from:)` uses `ClipboardMarkers.neverReplayed`. `SystemClipboardTests` stay unchanged
  and pass.
- [ ] **Step 5: Run** Platform `PasteboardSwap` and App `SkaldTests/SystemClipboardTests`; PASS.

### Task 2: The panel's policy from both apps (16)

**Depends on:** none
**Gate:** task review (privacy boundary)

**Files:**
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Engines/EngineRouter.swift:46-72`
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Engines/PanelSession.swift:26,43,55,96,108,181`
- Modify: `Skald/CompositionRoot.swift:268-322`
- Create: `Skald/Panel/PanelPolicy.swift`
- Test: `Packages/SkaldCore/Tests/SkaldCoreTests/EngineRouterTests.swift`,
  `Packages/SkaldCore/Tests/SkaldCoreTests/PanelSessionTests.swift`,
  `SkaldTests/PanelPolicyTests.swift` (new; `mise exec -- xcodegen generate` picks it up)

**Interfaces:**
- Produces: `public struct PanelApps: Sendable, Equatable { public let frontmost: String?;
  public let captured: String?; public init(frontmost: String?, captured: String?) }` in
  `EngineRouter.swift`; `EngineRouter.panelApp(_ apps: PanelApps) -> String?`: the captured app
  if it is `.thisMacOnly`, else the frontmost app if it is, else `captured ?? frontmost`;
  `EngineRouter.isKeptOnThisMac(_ app: String?) -> Bool` (the private `keptOnThisMac`, made
  public under that name). `PanelSession.init(..., apps: PanelApps, ...)` replaces `app: String?`.
- Produces (app target): `struct PanelPolicy: Equatable { let apps: PanelApps; let picker:
  [EngineKind]; let defaultEngine: EngineKind; let keptApp: String? }` with `static func
  make(frontmost: String?, capture: SelectionCapture?, router: EngineRouter) -> PanelPolicy`:
  `apps` from `frontmost` and `capture?.field.app`; the other three from `router.panelApp(apps)`
  (`keptApp` is that app when `router.isKeptOnThisMac` of it, else nil).

- [ ] **Step 1: Write the failing tests.** `EngineRouterTests.thePanelAppIsTheStricterOfTheTwo`
  with arguments over (frontmost mode, captured mode) in {On, This Mac only, nil app} each, plus
  a captured `FieldID.unknownApp`: expect `router.pickerEngines(app: router.panelApp(apps))` is
  `[.thisMac]` exactly when either app is This Mac only. `PanelSessionTests.
  aSessionWhoseFrontmostAppIsKeptOnThisMacMidRunSendsNothingMore`: like
  `anAppKeptOnThisMacWhileARunIsUnderWaySendsNothingMore`, with the Rig's apps
  `PanelApps(frontmost: chat, captured: notes)`, set `chat` to This Mac only while the gated
  request waits: expect `.unavailable(.claude, .keptOnThisMac, alternatives: [.thisMac])` and one
  request. A second case sets `notes` instead, same outcome.
  `PanelPolicyTests.theCapturedAppsPolicyReachesTheOpeningPanel`: `make(frontmost: "com.example.
  chat", capture: <a SelectionCapture in a field of "com.example.notes">, router: <notes This Mac
  only, Claude key present>)` gives `picker == [.thisMac]`, `defaultEngine == .thisMac`,
  `keptApp == "com.example.notes"`; with `capture: nil` the picker offers Claude and `keptApp`
  is nil; with chat This Mac only and notes On, `keptApp == "com.example.chat"`.
- [ ] **Step 2: Run; expect FAIL** (no `PanelApps`; compile failure counts).
- [ ] **Step 3: Implement** `PanelApps` and `panelApp`. `PanelSession` stores `apps` and, at each
  of its three router calls, asks `router.current` for `panelApp(apps)` and passes that app.
  The Rig in `PanelSessionTests` takes `apps:` (its existing `app:` callers become
  `PanelApps(frontmost: app, captured: nil)`).
- [ ] **Step 4: Implement `PanelPolicy` and wire `panelHotkeyPressed`** to it: `let policy =
  PanelPolicy.make(frontmost: source?.bundleIdentifier, capture: capture, router: router)`
  gives the picker, the default engine, `PanelSession(apps: policy.apps)` and the notice. The
  notice names `policy.keptApp`: `source.localizedName` when it is the frontmost app, else
  `NSRunningApplication.runningApplications(withBundleIdentifier:).first?.localizedName`, else
  the bundle id. No other use of `source?.bundleIdentifier` for policy stays in the closure.
- [ ] **Step 5: Run** Core `EngineRouterTests` and `PanelSessionTests`, App
  `SkaldTests/PanelPolicyTests`; PASS.

### Task 3: The scroll probe posts only to its field (21)

> Superseded in part by the final review: the check runs before every event and `onTarget` also
> takes the cursor and the posting point (spec, Design 21).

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
  `field`. Also in `ScrollDriveCheck`: `static func post(_ kind: ScrollKind, down: Bool,
  onTarget: () async -> Bool, emit: (ScrollStep) -> Void, pause: (Duration) async -> Void) async
  -> Bool`, with the top-level `struct ScrollStep: Equatable { let units: CGScrollEventUnit; let
  delta: Int32; let scroll: Int64; let momentum: Int64 }`: the gesture's steps as today (wheel,
  trackpad, momentum), asking `onTarget` before each `emit` and returning false, with nothing
  more emitted, at the first no.

- [ ] **Step 1: Write the failing test** `theDriveStaysOnItsField` with rows (elements as
  `String`): frontmost pid differs → false; chain `["field"]` → true; chain `["text", "field"]`
  → true; chain of 11 others then `"field"` → false; chain `["other window", "app"]` (same pid)
  → false; empty chain → false. `aGestureStopsAtTheFirstEventOffItsField`, for each
  `ScrollKind`: `onTarget` answers true once, then false; expect exactly one emitted step and
  `post` returning false.
- [ ] **Step 2: Run; expect FAIL** (no `ScrollDriveCheck`).
- [ ] **Step 3: Implement.** `ScrollTarget` keeps the drive's `pid` and its field `AXElement`.
  A `ScrollTarget` method, called on `AXQueue`, builds the hit chain with
  `AXUIElementCopyElementAtPosition` on the system-wide element at the point and up to
  `maxDepth` `kAXParentAttribute` steps, and answers `ScrollDriveCheck.onTarget` with
  `AXElement.focusedApplicationPID()`, comparing elements with `CFEqual`. It is asked before the
  click and before every single scroll event: the probe's `post` calls `ScrollDriveCheck.post`
  with an `emit` that builds and posts the `CGEvent` as `send` does today and a `pause` on its
  clock. On a no, the drive logs `scroll probe: the drive left its field; stopped` on
  `PlatformLog.probe`, posts nothing more and returns.
- [ ] **Step 4: Run** Platform `ScrollLagTraceTests`; PASS.

### Task 4: Review mode waits for the written paragraph (22, 23)

**Increment:** 2, on `fix/review-mode-recheck`, stacked on increment 1 (spec Decision 6).

**Depends on:** none
**Gate:** controller check

**Files:**
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Pipeline/CheckPipeline.swift` (`IssueSnapshot`,
  `accept`, `receive(.focused)`, `publish`, `startSpelling`, `startBackgroundSpelling`)
- Modify: `Packages/SkaldCore/Sources/SkaldCore/Issues/ReviewMode.swift`
- Modify: `Skald/Overlay/ReviewSession.swift:78-84`, `Skald/Overlay/OverlayController.swift:162-171`
- Test: `Packages/SkaldCore/Tests/SkaldCoreTests/CheckPipelineTests.swift`,
  `Packages/SkaldCore/Tests/SkaldCoreTests/ReviewModeTests.swift`

**Interfaces:**
- Produces: `public struct WriteRecheck: Sendable, Equatable { public enum State: Sendable,
  Equatable { case pending, rechecked, notRechecked }; public let issue: UUID?; public let state:
  State; public init(issue: UUID?, state: State); public static let none = WriteRecheck(issue: nil,
  state: .notRechecked) }` (the public init lets `SkaldTests` build one): `issue` is the accepted
  issue of the last write the pipeline recorded, `state` that write's state as of this snapshot;
  `IssueSnapshot.write: WriteRecheck`, init parameter `write: WriteRecheck = .none`;
  `ReviewMode.issuesChanged(_ issues: [Issue], checked: Bool, write: WriteRecheck) -> [Effect]`;
  `ReviewSession.snapshot(_:checked:write:sameField:)`.

- [ ] **Step 1: Write the failing pipeline tests** in `CheckPipelineTests`, with
  `Rig(makeSettings(model: false), guesses: tehGuesses)`; below, `pending`, `rechecked` and
  `notRechecked` stand for `WriteRecheck(issue: <the accepted id>, state: …)`.
  `aFixInALaterChunkIsRecheckedByItsExactText`: a paragraph over the chunk limit (1,200 UTF-16
  units) with "teh" in its second chunk; accept it, set the text with the fix: `write == rechecked`
  once the paragraph is checked. `anUndoIsCheckedAgain`: a paragraph whose only issue is the
  accepted one, at the caret; accept, then set the text back to before the write before the first
  read after it, `receive(.edited)`, `pass()`: spelling of the restored paragraph runs again and the
  accepted issue is visible; the same when the first read after the write lands in another window (a
  field over the read limit) and the undo comes before any read shows the corrected paragraph.
  `anUnreadableFieldAfterTheWriteIsNotRechecked`: after the accept, the fake's snapshot answers nil
  for the write's read: `write == notRechecked`; a nil answer for a read made stale by a later event
  leaves it `pending`. `aWriteAwayFromTheCaretIsCheckedOnlyOnceItsParagraphIs`: text `"I saw teh
  logs again today.\nWe found teh logs and teh file."`, caret 3; `check()`; accept the second
  paragraph's first issue; `access.set` the text with that fix applied, caret 3; `spelling.hold` the
  written paragraph; `pass()`; `spelling.waitForCalls(of: written, 1)`. Expect
  `lastPublished.checked == false`, `write == pending`. Release, drain: `checked == true`, `write ==
  rechecked`, the remaining "teh" visible. `aWriteNoReadCanShowIsNotRechecked`: a field over the
  read limit (filler as in `IssueTrackerTests` line 292), a checked paragraph far after the caret's
  window; accept its issue, set the text, `pass()`: `write == notRechecked`. The same for: a written
  paragraph inside the window but away from the caret (spec Decision 1); a caret paragraph the
  window cuts at its end; one it cuts at its start (the window starts at the written offset inside a
  paragraph that begins before it); a window that ends exactly at the written offset; a write whose
  paragraph no longer starts at its offset; a line inserted just before the written paragraph after
  the write (whole field: the inserted line starts at the offset, the written paragraph's spelling
  is held): `notRechecked` even once the inserted line is checked; an edit of the written paragraph
  after the write. `aWriteInTheCaretsParagraphCompletesWithNoLaterEvent`: model checks off, the
  written paragraph is the caret's; after `pass()` and the spelling job's end, with no further
  event, `write == rechecked` and `checked == true`.
  `aWriteThatReturnsAfterTheFocusLeftRecordsNothing`: hold the fake's `replace` (add a gate to
  `FakeTextAccess` if it has none), accept in A, focus B, release: B's snapshots are checked once B
  is, and `write == .none`; the same with focus A → B → A while `replace` is held: `write == .none`
  in A; a settings update (no focus change) while `replace` is held still records the write: `write
  == rechecked` once the paragraph is checked. `aFocusRoundTripAfterTheWriteIsNotRechecked`: accept
  in A, focus B, then A again before the written paragraph is checked; once A is checked, `write ==
  notRechecked`. `aLaterReadThatDropsTheParagraphMakesItNotRechecked`: a windowed field, the write
  rechecked in the caret's paragraph; move the caret far away (`access.set` with the same text and a
  caret in another window, `pipeline.receive(.caretMoved(field))`, `pass()`): `write ==
  notRechecked`. `aReadFromBeforeTheWriteDecidesNothing`: accept, then, before the write's read, end
  a held spelling job of another paragraph (which publishes): `write == pending`, `checked ==
  false`.
- [ ] **Step 2: Write the failing review tests** in `ReviewModeTests`, with `w(id, state)` for
  `WriteRecheck(issue: id, state: state)`. `aWriteAndItsRecheckMergedIntoOneSnapshotStillAdvance`:
  show `a`, accept, one `issuesChanged(next, checked: true, write: w(a.id, .rechecked))`, then
  `finished(.replaced)`: shows the nearest of `next`. `aWriteNotRecheckedClosesTheMode`: the same
  with `w(a.id, .notRechecked)` and `checked: false`: `finished(.replaced)` returns `[.close]`; in
  `.awaiting` such a snapshot returns `[.close]`. `aSnapshotNamingAnotherIssuesWriteIsNeverUsed`:
  accept `a`, then a checked snapshot with `w(b.id, .rechecked)` (an earlier card's write) and
  `finished(.replaced)`: the 8 s wait; then `w(a.id, .rechecked)` checked: shows the nearest.
  `aRecheckedWriteWhoseNewestSnapshotIsUncheckedWaits`: a checked `w(a.id, .rechecked)` snapshot,
  then an unchecked one, then `finished(.replaced)`: the 8 s wait. Migrate the existing tests in
  `ReviewModeTests` and `SkaldTests/ReviewSessionTests` without weakening them: snapshots before the
  recheck carry `.none` or the accepted issue's `.pending`, the one that stands for it `.rechecked`.
  An unchecked snapshot alone no longer advances anything, so a test that asserted that asserts the
  new rule instead. Keep both cases of
  `aCheckedListBeforeTheSuspensionOrForgottenByALaterOneIsNeverUsed`: a checked list whose write
  names no accepted issue is never used; a checked `.rechecked` list followed by an unchecked
  snapshot is not used at `finished(.replaced)`, which waits.
- [ ] **Step 3: Run Core `CheckPipelineTests` and `ReviewModeTests`; expect FAIL.**
- [ ] **Step 4: Implement the pipeline side.** A `LastWrite` holds the accepted issue's id, the
  field, the `focusGeneration` at accept, the written paragraph's field offset
  `issue.parent.range.location`, the written paragraph's text after the write (the parent's text
  with the same `writeText` in place of the same `writeRange` that `replace` was given, moved into
  the parent's coordinates: location `issue.chunk.range.location + writeRange.location -
  issue.parent.range.location`), and the `readRevision` after the write; nothing from a read is
  stored in it. A private `focusGeneration`, raised only by `receive(.focused)`, is captured before
  `replace`; on a `.replaced` outcome with it unchanged, record the `LastWrite`,
  `send(.forget(keys))` with every chunk key of the paragraph before the write (the written key with
  each chunk index of `Paragraphs.chunks(issue.parent)`), so the scheduler checks that text again
  whenever a read shows it, after an undo too, and call `receive(.edited(field))`, which dooms reads
  in flight and arms a read. `LatestRead` gains `revision: Int`, the `readRevision` its read was
  taken at: `read()` stores its captured `revision` in a private property just before
  `send(.snapshot(snapshot))`, which reaches `apply(.revalidate)` in the same actor turn, and
  `.revalidate` builds `LatestRead(snapshot, revision:)` from it. A private `writeState() ->
  WriteRecheck.State`, called by `publish`, decides from the current state alone: `.notRechecked`
  when `focusGeneration` differs from the write's; `.notRechecked` when the newest current-revision
  read of the field after the write answered nil (`read()` records that revision, as
  `unreadableRevision`, when `access.snapshot` returns nil and the revision is still current; a
  stale nil changes nothing; the current-revision nil branch calls `publish()` after recording it,
  so the outcome is published without another event) and no newer read reached `latest`; `.pending`
  while `latest` is not a read of its field with `revision` at least the write's; otherwise it looks
  in `latest.paragraphs` for a paragraph at the offset whose text has the same UTF-16 units as the
  written text, that the read holds whole (it starts after the window's start or the window starts
  at 0, and ends before the window's end or the window ends at the field's end) and that the
  scheduler checks (the snapshot holds the whole field, or it is the caret's paragraph, found as
  `Paragraphs.around` finds it). None: `.notRechecked`. `writeState` changes nothing: it only
  answers. Nothing removes issues here: the written paragraph's other issues follow the usual read
  rules. Found: `.rechecked` once `tracker.hasResults` holds for each of its chunk keys and no
  spelling or model job holds one, else `.pending`. `publish` sets `write = WriteRecheck(issue:
  lastWrite?.issue, state:)` (`.none` with no `LastWrite`), and `checked` is also false while it is
  `.pending`. The foreground and background spelling wrappers call `publish()` after they clear
  their job, so the last job's end is seen without another event.
- [ ] **Step 5: Implement the review side.** `ReviewMode` keeps the newest snapshot it is given
  (issues, checked, write) and the id it accepted; `suspended` and its comment go. Only a snapshot
  whose `write.issue` is the accepted id decides: `.notRechecked` closes, checked or not;
  `.rechecked` with `checked` goes on along its issues; anything else waits. In `.applying` the
  newest snapshot is only kept, and `finished(.replaced)` decides from it, else returns the 8 s wait
  as today; in `.awaiting` each snapshot decides at once. `ReviewSession.snapshot` and
  `OverlayController.received` pass `new.write` through, and the overlay's comment about the 8 s
  fallback says the recheck now survives coalescing.
- [ ] **Step 6: Run** Core `CheckPipelineTests`, `ReviewModeTests`, `IssueTrackerTests`, and App
  `SkaldTests/ReviewSessionTests`; PASS.
- [ ] **Step 7: Review fix round.** Test first, each test failing with its fix reverted. (a)
  Decision 4: first, publish only between events: a private `applying` depth raised around `send`'s
  effect loop; `publish()` returns while it is above zero, and the outermost `send` publishes after
  its loop. Test `aReadIsPublishedOnlyWithItsChecksStarted`, model checks on: first check the
  corrected text once with a model answer the guard discards, so its model check is remembered and
  none runs for it later; then a caret paragraph with two issues, accept one so that the paragraph
  reads as that corrected text, `pass()` until the read after the write. Observe every publish
  through an internal `observePublishes(_ observer: @escaping @Sendable (IssueSnapshot) -> Void)` on
  the pipeline (nil in the app), not the newest-only stream: no observed snapshot names the write
  `notRechecked` (the read drops the other old issue, whose forget published before the spelling job
  started); without the `applying` guard one does. Then `CheckScheduler.isChecking(_ keys:
  [ParagraphKey]) -> Bool`, true when one of the keys is the running model check's, in the model
  queue, the running background spelling's, or in the background queue. In `writeState`, once the
  read holds the written paragraph: `.pending` while a spelling or model job of the pipeline holds
  one of its chunk keys or `scheduler.isChecking(keys)`; else `.rechecked` when
  `tracker.hasResults(for: keys, in:)`, else `.notRechecked`. Tests:
  `aWrittenParagraphInALanguageSkaldDoesNotSpellIsNotRechecked`: a whole field, the caret's
  paragraph in English and another in Dutch with an issue; accept the Dutch issue, then turn the
  Dutch typing check off with `update` before the read after the write: `write == notRechecked`,
  `checked == true`; `aWrittenCaretParagraphNoCheckReachesIsNotRechecked`: the caret's paragraph in
  Dutch, with its typing check turned off the same way and no Claude: `notRechecked`;
  `aWrittenCaretParagraphWaitsForItsModelCheck`: English, model checks on, the model engine gated:
  `pending` after spelling ends, `rechecked` once the gate opens.
  `aWrittenParagraphQueuedBehindAnotherWaits`: a whole field, the written paragraph above the
  caret's, a nearer paragraph below it that the write's read shows edited, with that edit's spelling
  held: `pending` while the written paragraph is queued behind it with no job, `rechecked` once it
  is released; without `isChecking` it reads `notRechecked`. (b) `CheckScheduler`: a `.forget`
  naming the running model job's key makes its `.modelFinished` leave `modelChecked` as it is.
  Tests: in `CheckSchedulerTests`, forget during a model job, finish it, then a snapshot of that
  text queues its model check again; in `CheckPipelineTests`, `anUndoIsModelCheckedAgain` with model
  checks on and the old text's model job held across the accept. (c) Coverage for the nil-read rule
  as it stands, which no test pins (they pass today and must fail when the rule is made sticky,
  `unreadableRevision != nil`): `aNilReadBeforeTheAcceptDecidesNothing` (a nil read, then the
  accept: `pending` at once, before the read timer fires, then `rechecked`) and
  `aSuccessfulReadAfterANilOneDecides` (accept, nil read, a successful read: `rechecked`).
- [ ] **Step 8: A recheck cut short (spec Decision 8).** Test first, in `CheckPipelineTests`, each
  with a write in the caret's paragraph whose read after the write has happened.
  `aRerouteWhileTheWrittenParagraphIsSpelledKeepsItPending`: model checks off, its spelling held;
  `update` with the same settings, release, drain: `pending` and not checked, then `pass()`:
  `rechecked` and checked. `aRerouteDuringTheWrittenParagraphsModelCheckKeepsItPending`: model
  checks on, the model engine held; the same `update`: `pending`, then `pass()` and the model's
  answer: `rechecked`. `aLateEditNoticeKeepsTheWritePending`: spelling held, `receive(.edited)` with
  the text unchanged, release, drain: `pending`, then `pass()`: `rechecked`.
  `aWriteStaysRecheckedWhenNoReadIsOwed`: a rechecked write, then `update` with the same settings
  when that schedules no read, then `receive(.caretMoved)`: `rechecked` and checked each time
  (passes before the fix; fails when the rule is "any newer read"). Code: `CheckScheduler` keeps whether it
  `owesRead`: true from an edit of the current field, a focus on a field, a resume, a reread and a
  recheck, false from `check(_:)`; `writeState` is `.pending` for a paragraph the read holds while
  `scheduler.owesRead`, asked after its unreadable-field branch, so a read that answers nil ends as
  `.notRechecked` whatever is owed.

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

> Superseded in part by the final review: a success under an earlier key keeps its result, without
> counting for the backoff or the status (spec, Design 18).

**Depends on:** none (it shares `CheckPipeline.swift` with Task 4, which increment 2 stacks on top of it)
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

> Superseded in part by the final review: a paste the field is found to show by the time the
> writer's check returns finishes replaced, not unconfirmed (spec, Design 13).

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
- Produces: `public enum EvalSet { public static func load(_ url: URL) throws(EvalUsageError) ->
  [EvalCase] }`: the CLI's only way to load a set. It wraps `EvalScorer.loadJSONL`, turns a read
  failure into `cannot read <path>: <error>` and an empty set into `no cases in <path>`.

- [ ] **Step 1: Write the failing test** `anEmptySetIsAUsageError`: an empty file and a
  whitespace-only file each make `EvalSet.load` throw `EvalUsageError(message: "no cases in
  <path>")`; a missing file throws a message that starts `cannot read <path>`; a file with one
  case loads it.
- [ ] **Step 2: Run; expect FAIL** (no `EvalSet`).
- [ ] **Step 3: Implement**, and replace `main.swift`'s own `EvalScorer.loadJSONL` call with
  `EvalSet.load`, `stop(error.message)` on throw (exit 2). `rg -n loadJSONL
  Packages/SkaldPlatform27/Sources/skald-eval` then finds nothing.
- [ ] **Step 4: Run** Platform `EvalOutputFilesTests`; PASS.

### Task 11: The README's summary line (20)

**Depends on:** none
**Gate:** controller check

**Files:**
- Modify: `README.md:3-5`

- [ ] **Step 1:** The summary sentence says Skald checks on your Mac unless you turn on Claude for
  Dutch and French. Keep the paragraph's other wording.
- [ ] **Step 2:** Check across line breaks: `rg -U -c 'runs on your\s+Mac\.' README.md` finds
  nothing (it finds the claim on `main`), and `awk 'NR>=3 && NR<=6' README.md | rg -c Claude`
  finds the opt-in in the summary paragraph.

## After the last task

Each increment finishes on its own (spec Decision 6). Increment 1 holds Tasks 1-3 and 5-11; increment 2 holds Task 4.

### Increment 1

1. The controller runs the full suite (Core, Platform, App, script tests), actionlint and the Debug
   build check: `xcodebuild -project Skald.xcodeproj -scheme Skald -configuration Debug
   -derivedDataPath build/dd.noindex CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= -quiet build`. Running
   the app needs Michael's Accessibility grant, so the scroll probe look (spec Done when 4) is his,
   in the PR's Check by hand.
2. `change-facts origin/main...HEAD` into the ledger; the final whole-branch review on
   `sp-architect`; its fixes; on the head that holds them, the full suite, actionlint and the Debug
   build check again; then Codex's pre-merge review of
   `origin/main...fix/merged-range-review-followups` until it approves. A fix after any of these
   reruns the checks and the review on its head.
3. Push; open the PR ready for review, `--assignee @me`, `--base main`. The body has `## What`, `##
   Why`, `## How to verify`, then the triage table of all 25 findings (verdict, and the commit for
   each fix, 22/23 pointing at increment 2), the rulings on 6 and 25 and on the findings that do not
   hold, then `merge-state`'s stdout (`--spec`, `--boundary` for the panel policy, the clipboard and
   the probe's posted input, `--check` for the probe look and for the decisions), `Decisions made
   without you` and `After merge`. The spec's status stays In progress.

### Increment 2

1. Its own `wt` line, `fix/review-mode-recheck`, from increment 1's pushed branch: Task 4's commits,
   then its own full suite, final review on `sp-architect` and Codex pre-merge of
   `origin/fix/merged-range-review-followups...fix/review-mode-recheck`.
2. Its PR targets `fix/merged-range-review-followups`, with `merge-state --hold "until increment 1
   merges and this PR has a fresh review against main"`. Once increment 1 has merged: rebase onto
   `origin/main`, a fresh pre-merge round of `origin/main...fix/review-mode-recheck`, then the
   retarget to `main` and `merge-state` again.
3. Its last commit sets the spec's `**Status:** Implemented` with both PRs' links. On the rebased
   head with that commit, before the fresh pre-merge round: the full suite (Core, Platform, App,
   script tests), actionlint and the Debug build check again.
