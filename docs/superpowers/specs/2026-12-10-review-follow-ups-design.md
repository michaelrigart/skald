# Fixing what holds of Codex's review of Skald v1 — design

**Date:** 2026-12-10
**Status:** In progress
**Sign-off:** pending
**Branch:** `fix/merged-range-review-followups`, from `main` at 1b86d62 (the merge of PR #1)
**Size:** about 150 lines of non-test code (added plus deleted): the review-mode recheck count
(about 45, in `CheckPipeline.swift`, `ReviewMode.swift`, `OverlayController.swift`), the scroll
probe's target check (about 25), the panel's policy app (about 20, `EngineRouter.swift` and
`CompositionRoot.swift`), the read-window rule (about 15), the card's alternatives (about 12),
the concealed clipboard (about 8), the eval set (about 6), the paste notice (about 3), the Studio
URL (about 3). Estimated from the triage agents' reading of each file at 1b86d62.

## Summary

Codex reviewed skald #1 in four ranges on 2026-12-10 and raised 25 findings (6 P1). Checked
against `main`: 11 hold (7 and 14 are one), 8 were fixed by a later commit of #1, 5 do not hold.
This change fixes the 10 that hold test first and rules on the 11th (25). Two touch the privacy
boundary: the panel applies the stricter policy of the app frontmost at the hotkey and the app
whose text it captured (16), and Skald never reads a concealed clipboard item's data (7/14). The
choices Michael made in the interview: the stricter policy, one recheck count for review mode,
dropping out-of-window issues when the field's length changes, refusing a Studio URL with a query
or fragment, and a README summary line that names the Claude opt-in. One increment, no stops.

## Mandate
- **Goal.** Before Skald's first release, fix the review findings that still hold on `main` and
  rule on the rest, so that text from an app kept on This Mac is never offered to a remote engine
  and a concealed clipboard item is never read.
- **Done when.**
  1. The PR carries the triage table below, every finding with its verdict and evidence.
  2. 16: a test shows the panel offers only This Mac when either the app frontmost at the press
     or the captured field's app is This Mac only.
  3. 7/14: a test shows a concealed or transient clipboard item's data is read 0 times and the
     paste is refused.
  4. 21: a test shows the drive's target check refuses a changed frontmost app, a window of
     another app at the point, and a field that no longer holds the point; one look at a Debug
     build (Check by hand) shows the drive stops after a switch to Finder.
  5. 22, 23: tests show that after Skald's own write review mode moves on only once the written
     paragraph is rechecked, also when the stream keeps only the newest snapshot.
  6. 2, 24, 13, 8, 9: each has a test that fails on `main` and passes with its fix.
  7. The PR rules on 25, and on each finding that does not hold, with its evidence.
  8. Core, Platform and App suites, the script tests and actionlint pass on the final commit;
     Codex's pre-merge review approves; the PR is open, assigned to Michael, with its merge state.
     No release, tag or notarisation.
- **May touch.** `michaelrigart/skald` only: `Packages/SkaldCore/`, `Packages/SkaldPlatform27/`,
  `Skald/`, `SkaldTests/`, `README.md`, `docs/superpowers/`. Not `scripts/`, `.github/`,
  `project.yml`, `CHANGELOG.md`, signing or entitlements.
- **Increments.** One.
- **Dependencies.** None.
- **Pre-authorised actions.** None.
- **Decisions I expect to make without you.**
  1. An `NSPasteboardItemDataProvider` is not asked synchronously in the test process: inject the
     per-item data read into `PasteboardSwap.init` and count calls to it instead.
  2. With the captured field in another app than the one frontmost at the press, Replace still
     activates the frontmost app and the write is refused after its 1 s focus wait, as today: it
     fails safe, so it stays, and the PR says so.
  3. The probe's target check fails mid-drive: stop the drive and log why; never pause and resume.
  4. A fix's test cannot be made to fail on `main` deterministically: keep the fix only with a
     test hook that makes the ordering explicit; otherwise rule on the finding with its evidence.
  5. The written paragraph is gone after the write (the fix removed a line break): the write
     counts as rechecked once the paragraph now at its offset is checked, or, with none there, at
     the first read after the write.

## Triage

Every verdict was read at 1b86d62; the fixing commits are ancestors of 7071f27, PR #1's head,
and come after the range the finding was raised in.

| # | Where | Verdict | Evidence |
|---|---|---|---|
| 1 | CheckPipeline late snapshot | fixed, 83bdf36 | a read whose `readRevision` went stale is dropped |
| 2 | IssueTracker out-of-window offsets | holds | an insert keeps an out-of-window issue at its old offset |
| 3 | IssueTracker twin issues | does not hold | twins are removed together and shown once (b81faa4) |
| 4 | TextDiff whitespace splice | fixed, 2288a20 | `OutputCleaner.keepingEdges` keeps the chunk's edges |
| 5 | CheckPipeline stale unavailable | does not hold | an error after cancel becomes `.cancelled`; availability is device-wide |
| 6 | FieldProbe AX write | does not hold | confirm, `isSettable` and write run in one AXQueue job |
| 7, 14 | PasteboardSwap concealed read | holds | every type's data is read before the concealed check |
| 8 | StudioEngine URL join | holds | the route is appended to the raw string, after a query or fragment |
| 9 | skald-eval empty set | holds | zero cases exit 0 |
| 10 | PasteWriter clipboard check | fixed, 9ed11c3 | `clipboardHeld` is the last check in the posting job |
| 11 | SystemTextAccess paragraph | fixed, 886e202 | `paragraphUnchanged` runs in the posting job |
| 12 | OverlayController badge | fixed, 5c2c0cd | the badge shows in every checked field |
| 13 | PasteWriter late paste notice | holds | `fieldChanged` can run before the pending restore registers |
| 15 | ProcessCPUTests | does not hold | no other child process runs in that test process |
| 16 | CompositionRoot panel policy | holds | policy from the app frontmost at the press, text from a later focus lookup |
| 17 | CheckPipeline cloud before send | fixed, 4d48d90 | the request waits for `showClaude` |
| 18 | CheckPipeline old-key backoff | does not hold | `update` cancels the job before `resetClaude` runs, in one consumer |
| 19 | TextAccessRules overflow | fixed, 3b4b796 | `fits(in:)` never computes `end` |
| 20 | README promise | fixed, 30e29e4 | README and CHANGELOG name the Claude opt-in; summary line tightened here |
| 21 | ScrollLagProbe coordinates | holds | the point is fixed once; click and scrolls are posted without a check |
| 22 | CheckPipeline review completion | holds | `checked` looks only at the caret's paragraph |
| 23 | OverlayController coalescing | holds | newest-only buffering can drop the unchecked snapshot review needs |
| 24 | OverlayController card alternatives | holds | a card keeps alternatives the pipeline withdrew |
| 25 | ReviewKeys missed key-up | ruled | a stale `isDown` would drop presses; see Rulings |

## Design

Each fix restores one invariant, stated here and in its commit.

- **Panel policy (16).** *Captured text is offered only the engines both apps allow.*
  `EngineRouter` gains `panelApp(frontmost:captured:)`: the captured field's app if it is This
  Mac only, else the frontmost app if it is, else the captured app, else the frontmost one.
  `panelHotkeyPressed` passes its result everywhere it passes `source?.bundleIdentifier` today:
  `pickerEngines`, `panelDefault`, `PanelSession(app:)` (rechecked before every request) and the
  "kept on This Mac" notice, which names that app. Clipboard text keeps the frontmost app.
- **Concealed clipboard (7/14).** *No payload of a concealed or transient item is read into
  Skald.* `PasteboardSwap.init` checks an item's types first and reads no data from an item that
  carries a never-replayed type; `canRestoreFaithfully` is false for it. The probe's paste path
  uses the same type, so it is covered too.
- **Scroll probe (21, Debug only).** *Synthetic input goes only to the field the drive started
  on.* Before the click and before each gesture, a check on AXQueue asks: the frontmost pid is the
  drive's, the element at the point belongs to that pid, and the field's frame still holds the
  point. A pure predicate decides from those three answers; on any no the drive stops and logs.
- **Review mode after a write (22, 23).** *After Skald's own write, review mode moves on only
  once the written paragraph is rechecked, whatever snapshots the stream drops.* On a `.replaced`
  accept the pipeline records a pending write: the field, the written paragraph's offset, and the
  read count then. While it is pending, `checked` is false. It is done when a later read's
  paragraph at that offset has a spelling result for every chunk and no check running; then
  `IssueSnapshot.rechecks`, a count that only rises, goes up by one. A focus change drops it.
  `ReviewMode` records the count at accept and continues when a checked snapshot carries a higher
  one; its `suspended` flag goes. The 8 s wait stays as the fallback.
- **Read window (2).** *A location key outside the read window survives a read only when the
  field's length is what it was at the read before.* `ParagraphKeys.isGone` takes the previous
  length; `IssueTracker` and `CheckScheduler`, its two callers, keep the last length per field.
- **Card alternatives (24).** *A ready card shows only the alternatives the pipeline holds.* On
  each snapshot the overlay updates a ready card's alternatives from the issue with its id.
- **Paste notice (13).** *Every paste that lands is seen by a read or by a notice handled after
  its restore is registered.* After registering the pending restore, the writer runs
  `fieldChanged(field)` once.
- **Studio URL (8).** `StudioEndpoint.isConfigured` is false for a URL with a query or fragment.
- **Eval set (9).** An empty set is a usage error, exit 2, from a helper beside
  `EvalOutputFiles.requireFresh`.
- **README (20).** The summary line says checking runs on the Mac unless Claude is turned on.

## Rulings

- **25.** Not fixed. Nothing shows Carbon losing a key-up for a registered hotkey, and the fix,
  a poll that clears `isDown` when the system reports the key up, can clear a key that is still
  held when `CGEventSource.keyState` lags, so a held key would act twice ("a held key acts once",
  upgrade spec). Leaving review recovers: `release()` reconciles with the physical keys.
- **18.** No caller reaches it: `PipelineFeed`'s one consumer runs `update` (which cancels the
  job) before `resetClaude`. A key generation would harden it; no failure needs it today.
- **3, 5, 6, 15** as in the table.

## Tests

Test first for each fix; each test fails with its fix reverted.

- 16: `EngineRouterTests`, every pair of This Mac only and On for the two apps, and nil for each.
- 7/14: `PasteboardSwapTests`, a private pasteboard with a concealed item whose `.string` comes
  from a counting provider: no read, `canRestoreFaithfully` false.
- 21: `ScrollLagTraceTests`, the predicate's rows for each of the three answers.
- 22, 23: `CheckPipelineTests`, an accept in a paragraph away from the caret with the written
  paragraph's spelling held: `checked` stays false and `rechecks` unchanged until it is released.
  `ReviewModeTests`, a suspension and a recheck merged into one checked snapshot still advance.
- 2: `IssueTrackerTests`, a windowed read, then a read of the field with text inserted before the
  window: the out-of-window issue is dropped.
- 24: `CardOutcomeTests`, a card refreshed to fewer alternatives copies no withdrawn one.
- 13: `PasteWriterRulesTests`, a read hook that delivers the paste notice before the writer
  resumes: the clipboard is restored.
- 8: `StudioEngineTests` or the settings tests, rows with a query and with a fragment.
- 9: `EvalOutputFilesTests`, an empty and a whitespace-only set.

## Risks

- The pending write keeps the tick off longer after an accept: the badge keeps its count while
  the field is rechecked (upgrade spec), so nothing new shows; review's hand checks before the
  first release cover it end to end.
- Dropping out-of-window issues on a length change lowers the count in fields over 20,000
  characters while typing; they return when the caret brings their paragraph into the window.
- 21 cannot be shown end to end by a unit test: Check by hand, with a Debug build.

## Rejected alternatives

- 16: the captured app's policy alone; capturing the focus lookup before reading the frontmost app.
- 22, 23: fixing 22 alone and leaving 23 to the 8 s wait; carrying the written paragraph's other
  issues across the write; a separate snapshot flag for review mode.
- 2: shifting out-of-window offsets by the length change.
- 8: building the URL with `URLComponents` and keeping the query.
- 25: a check of the physical key at press time.
