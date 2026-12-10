# Fixing what holds of Codex's review of Skald v1 — design

**Date:** 2026-12-10
**Status:** In progress
**Sign-off:** Michael, 2026-12-10: "go" (the spec at f0f555b, after his "I follow your recommendations" in the interview)
**Branch:** `fix/merged-range-review-followups`, from `main` at 1b86d62 (the merge of PR #1)
**Size:** about 180 lines of non-test code (added plus deleted): the review-mode recheck count
(about 55, in `CheckPipeline.swift`, `ReviewMode.swift`, `OverlayController.swift`), the panel's
two apps (about 30, `EngineRouter.swift`, `PanelSession.swift`, `CompositionRoot.swift`), the
scroll probe's target check (about 25), the read-window rule (about 15), the card's alternatives
(about 15), the concealed clipboard (about 12), the Claude key generation (about 6), the eval set
(about 6), the paste notice (about 3), the Studio URL (about 3). Estimated from a reading of each
file at 1b86d62.

## Summary

Codex reviewed skald #1 in four ranges on 2026-12-10 and raised 25 findings (6 P1). Checked
against `main`: 8 were fixed by a later commit of #1, 3 do not hold, 2 hold narrowly and get a
ruling (6, 25), and 12 hold and are fixed here, test first (7 and 14 are one finding). Two touch
the privacy boundary: the panel offers only the engines that both the app frontmost at the hotkey
and the app whose text it captured allow, checked again before every request (16); and Skald
never reads a concealed or transient clipboard item's data (7/14). Michael's interview choices:
the stricter policy, one recheck count for review mode, dropping out-of-window issues when the
field's length changes, refusing a Studio URL with a query or fragment, and a README summary line
that names the Claude opt-in. Two increments since Decision 6, 22/23 in the second; no stops,
no dependencies.

## Mandate
- **Goal.** Before Skald's first release, fix the review findings that still hold on `main` and
  rule on the rest, so that text from an app kept on This Mac is never offered to a remote engine
  and a concealed clipboard item is never read.
- **Done when.**
  1. The PR carries the triage table below, every finding with its verdict and evidence.
  2. 16: tests show the panel opens offering only This Mac when either the app frontmost at the
     press or the captured field's app is This Mac only, and that when one of them becomes so
     while the panel is open, its next remote request is refused with This Mac as the only
     alternative.
  3. 7/14: a test shows that for a concealed and for a transient item Skald's data read is called
     0 times and staging the fix is refused.
  4. 21: a test shows the drive's target check refuses a changed frontmost app and a point over
     an element that is not the field or inside it, the same app's other window included; one
     look at a Debug build (Check by hand) shows the drive stops after a switch to Finder.
  5. 22, 23: tests show that after Skald's own write review mode moves on only once the written
     paragraph is rechecked, also when the stream keeps only the newest snapshot, and closes
     when no read can recheck it.
  6. 2, 13, 18, 24, 8, 9: each has a test that fails on `main` and passes with its fix.
  7. The PR rules on 6 and 25, and on each finding that does not hold, with its evidence.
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
  1. With the captured field in another app than the one frontmost at the press, Replace still
     activates the frontmost app and the write is refused after its 1 s focus wait, as today: it
     fails safe, so it stays, and the PR says so.
  2. The probe's target check fails mid-drive: stop the drive and log why; never pause and resume.
  3. A fix's test cannot be made to fail on `main` deterministically: keep the fix only with a
     test hook that makes the ordering explicit; otherwise rule on the finding with its evidence.
  4. Walking up from the hit-tested element to the field takes more than a few parents in some
     app: bound the walk (about 10 levels) and treat a longer chain as not the field.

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
| 6 | FieldProbe AX write | ruled | one AX call between confirm and write; see Rulings |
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
| 18 | CheckPipeline old-key backoff | holds (latent) | nothing checks the key before `backoff.failed`; only actor job order protects it |
| 19 | TextAccessRules overflow | fixed, 3b4b796 | `fits(in:)` never computes `end` |
| 20 | README promise | fixed, 30e29e4 | README and CHANGELOG name the Claude opt-in; summary line tightened here |
| 21 | ScrollLagProbe coordinates | holds | the point is fixed once; click and scrolls are posted without a check |
| 22 | CheckPipeline review completion | holds | `checked` looks only at the caret's paragraph |
| 23 | OverlayController coalescing | holds | newest-only buffering can drop the unchecked snapshot review needs |
| 24 | OverlayController card alternatives | holds | a card keeps alternatives the pipeline withdrew |
| 25 | ReviewKeys missed key-up | ruled | a stale `isDown` would drop presses; see Rulings |

## Design

Each fix restores one invariant, stated here and in its commit.

- **Panel policy (16).** *Captured text is offered only the engines both apps allow, as the
  settings stand at each request.* A `PanelApps` value holds the app frontmost at the press and
  the captured field's app. `EngineRouter.panelApp(_:)` returns the one whose policy governs: the
  captured app if it is This Mac only, else the frontmost app if it is, else the captured app,
  else the frontmost one. `PanelSession` keeps the `PanelApps` and asks `panelApp` of the current
  router before every request, where it asks with one app today. `panelHotkeyPressed` uses it for
  the picker, the default engine and the "kept on This Mac" notice, which names that app.
  Clipboard text has no captured app, so the frontmost app's policy applies, as today.
- **Concealed clipboard (7/14).** *No payload of a concealed or transient item is read into Skald.*
  `PasteboardSwap.init` takes the per-type data read as a parameter (the pasteboard's by default),
  checks an item's types first, and reads nothing from an item that carries a never-replayed type;
  `canRestoreFaithfully` is false for it and `stage` refuses. The probe's paste path uses the same
  type, so it is covered too. The panel's clipboard text (`SystemClipboard.text`) checks every
  item's types at one change count, reads strings only from the items it checked, and gives no text
  if the change count moved during the read; `SystemClipboardTests` pin that a protected item's
  string is never requested. It takes its list of never-replayed types from `PasteboardSwap`, so the
  list is defined once.
- **Scroll probe (21, Debug only).** *Synthetic input goes only to the field the drive started on.*
  Before the click and before every scroll event, a check on AXQueue reads the cursor and asks
  whether it is still within 1 pt of the point the probe posts at (a posted event goes to the window
  under the cursor), whether the frontmost pid is the drive's, and whether the element at the point
  is the drive's field or lies inside it (equal to it, or reached from it by at most 10 `AXParent`
  steps, the walk stopping at the field). A pure predicate decides from those answers; on any no the
  drive stops, logs why and posts nothing more.
- **Review mode after a write (22, 23).** *After Skald's own write, review mode moves on only once
  the written paragraph is rechecked, and never on a list that lacks it, whatever snapshots the
  stream drops.* On a `.replaced` accept the pipeline records the field's last write: the accepted
  issue's id, the field, the focus generation, the written paragraph's field offset, the exact text
  Skald left there, and the read count then. A write that returns after the focus left its field
  records nothing. Every snapshot carries `IssueSnapshot.write`: that issue's id and the write's
  state, decided again at every publish from the newest read of the field; the pipeline publishes
  only once all of an event's effects are applied, so no snapshot shows a read whose checks are not
  yet started. *Pending* while no read taken after the write exists, or while that read holds the
  written paragraph and Skald still has work on it: a check of it running or queued, or a read owed
  that may check it again (Decision 8); `checked` is false while it is pending. The read holds the
  written paragraph when it has a paragraph that starts exactly at the written offset with exactly
  the written text, holds it whole (a line break or the field's start
  before it, and a line break or the field's end after it, inside the window), and Skald checks it
  (the read holds the whole field, or it is the caret's paragraph; Decision 1). *Rechecked* when it
  does, Skald has no work left on it, and it has a result for every chunk. *Not rechecked*
  when the focus left the field since the write, the field could not be read after it, or the read
  does not hold the written paragraph (the offset lies outside the window or at its end, the window
  cuts it, it is away from the caret in a field over the read limit, its text or position changed,
  or the write left no paragraph there), or Skald has finished with the paragraph without a result
  for every chunk (its language not checked there or not detected, or a model answer discarded;
  Decision 4). At the accept the scheduler also forgets every chunk key of the paragraph as it was
  before the write, so that text is spelled and model-checked again whenever a read shows it, after
  an undo too, even when a check of it that started before the accept ends after it; the paragraph's
  other issues follow the usual read rules (a read that covers the paragraph drops them, and one
  that does not keeps them only while the field's length is unchanged, (2); Decision 3).
  `ReviewMode` keeps the newest snapshot it is given and, after its accept, decides only from one
  whose write names the issue it accepted: not rechecked closes, checked or not; rechecked and
  checked goes on along that snapshot's list; anything else waits (Decision 2). Its `suspended` flag
  goes. The 8 s wait stays as the fallback.
- **Read window (2).** *A location key outside the read window survives a read only when the
  field's length is what it was at the read before.* `ParagraphKeys.isGone` takes the previous
  length; `IssueTracker` and `CheckScheduler`, its two callers, keep the last length per field.
- **Claude key (18).** *A failure from a request made with an earlier key never counts against
  the current one.* `resetClaude` raises a key generation; `checkModel` captures it before `ask`
  and records success or failure in the backoff only if it is unchanged.
- **Card alternatives (24).** *A ready card shows only the alternatives the pipeline holds.*
  `IssueCardModel.survives(visible:in:)` becomes `received(_:in:)`, which takes the snapshot's
  issues, decides survival as today and updates a ready card's alternatives from its issue; the
  overlay's per-snapshot `cards.retain` calls it.
- **Paste notice (13).** *Every paste that lands is seen by a read or by a notice handled after its
  restore is registered.* After registering the pending restore, the writer runs
  `fieldChanged(field)` once; a paste the field is found to show by the time that check returns, by
  the check itself or by a notice that beat it, finishes as replaced, not unconfirmed, whatever the
  clipboard restore found, so the card never says the clipboard holds the fix after Skald restored
  it.
- **Studio URL (8).** `StudioEndpoint.isConfigured` is false for a URL with a query or fragment.
- **Eval set (9).** An empty set is a usage error, exit 2, from a helper beside
  `EvalOutputFiles.requireFresh`.
- **README (20).** The summary line says checking runs on the Mac unless Claude is turned on or a
  Mac Studio is set up (Decision 7).

## Rulings

- **6.** Not fixed. Between the marker selection's confirmation and `setSelectedText` lies one AX
  call (`isSettable`), in one AXQueue job. The target app can still move its selection on its own
  event loop in that gap; AXQueue orders Skald's calls, not the app's. A recheck before the write
  would leave the same one-call gap. The probe is Debug-only and writes into a scratch field the
  user typed the marker into.
- **25.** Not fixed. Nothing shows Carbon losing a key-up for a registered hotkey, and the fix,
  a poll that clears `isDown` when the system reports the key up, can clear a key that is still
  held when `CGEventSource.keyState` lags, so a held key would act twice ("a held key acts once",
  upgrade spec). Leaving review recovers: `release()` reconciles with the physical keys.
- **3, 5, 15** as in the table.

## Tests

Test first for each fix; each test fails with its fix reverted.

- 16: `EngineRouterTests`, every pair of This Mac only and On for the two apps, and nil for each;
  `PanelSessionTests`, a session opened with both apps on whose frontmost app is then set to This
  Mac only: the next remote request is refused as kept on This Mac, with only This Mac offered.
- 7/14: `PasteboardSwapTests`, for each never-replayed type, an item with it and `.string`: the
  injected read is never called, `canRestoreFaithfully` is false, `stage` returns `.unrestorable`;
  `SystemClipboardTests`, a plain item followed by a concealed one: the panel gets no text.
- 21: `ScrollLagTraceTests`, the predicate's rows: another frontmost pid; the field itself; an
  element inside the field; another element of the same pid; an element of another pid; the field at
  the 11th and the 12th place of the chain; no cursor; a cursor 2 pt off on either axis, and 1 pt
  off. A gesture stops at the first event the check refuses.
- 22, 23: `CheckPipelineTests`, an accept in a paragraph away from the caret with the written
  paragraph's spelling held: `checked` stays false and the write pending until it is released, then
  it is rechecked; a windowed field written outside the next read's window: not rechecked; not
  rechecked too for a window that ends exactly at the written offset or cuts the paragraph, a line
  inserted before it, an edit of it, a focus round trip, and a written paragraph Skald finishes with
  no result for every chunk: away from the caret in a language it does not spell, or the caret's
  with neither spelling nor a model on for its language (Decision 4); with model checks on, the
  caret's written paragraph stays pending until its model check ends. A reroute while the written
  paragraph is spelled or model-checked, or an edit event while it is spelled: pending until the
  next read, then rechecked; a reroute with no check running and no read in flight, or a caret
  move, leaves a rechecked write rechecked (Decision 8). A field that could not be read
  before the accept, or whose nil read a successful one follows, still reaches rechecked. An undo,
  at once or after a read in another window, is spelled again; with model checks on, also when the
  model check of the old text ends after the accept. `ReviewModeTests`: a write and its recheck
  merged into one checked snapshot still advance; a write not rechecked closes the mode, also in an
  unchecked snapshot; a snapshot naming another issue's write is never used.
- 2: `IssueTrackerTests`, a windowed read, then a read of the field with text inserted before the
  window: the out-of-window issue is dropped.
- 18: `ClaudeTypingTests`, a request held by its engine, `resetClaude`, then a key-rejected
  answer: the status shows no trouble and the next paragraph is asked.
- 24: `CardOutcomeTests`, an open ready card given a snapshot whose issue with the same id has
  fewer alternatives: it shows only those and copies no withdrawn one.
- 13: `PasteWriterRulesTests`, a read hook that delivers the paste notice before the writer resumes:
  the clipboard is restored and the write's outcome is replaced.
- 8: `StudioEngineTests` or the settings tests, rows with a query and with a fragment.
- 9: `EvalOutputFilesTests`, an empty and a whitespace-only set.

## Risks

- The pending write keeps the tick off longer after an accept: the badge keeps its count while
  the field is rechecked (upgrade spec), so nothing new shows; review's hand checks before the
  first release cover it end to end.
- Dropping out-of-window issues on a length change lowers the count in fields over 20,000 characters
  while typing; they return when the caret enters their paragraph, since a windowed read checks only
  the caret's paragraph; with Claude checking while typing, such a paragraph is sent to Claude
  again, the same text as before. In such a field, accepting a fix anywhere outside the caret's
  paragraph closes review mode (Decision 1), as does a fix that leaves no paragraph where the
  written one started.
- 21 cannot be shown end to end by a unit test: Check by hand, with a Debug build.

## Increments

- **1. Review follow-ups** (`fix/merged-range-review-followups`): every fix but 22/23, with this
  spec and the plan; about 400 lines. The default branch works with it alone: review mode after a
  write behaves as today, with its 8 s fallback.
- **2. Review mode after a write** (`fix/review-mode-recheck`, stacked on 1): 22/23, the plan's Task
  4 with its Step 7; about 250 lines. It sets this spec's status to Implemented.

## Rejected alternatives

- 16: the captured app's policy alone; one app fixed at opening; capturing the focus lookup before
  reading the frontmost app; refreshing an open panel's picker when a mode changes (today a
  refused request offers the alternatives, as for one app).
- 22, 23: fixing 22 alone and leaving 23 to the 8 s wait; carrying the written paragraph's other
  issues across the write; a separate snapshot flag for review mode; counting a write no read
  covers as rechecked; waiting out the 8 s for it; a read centred on the written offset; deciding
  from the window's bounds whether a read covers the written offset.
- 2: shifting out-of-window offsets by the length change.
- 8: building the URL with `URLComponents` and keeping the query.
- 21: comparing the pid and the field's frame only.
- 25: a check of the physical key at press time.

## Decisions made without you

1. **A written paragraph Skald will not spell (plan review, 2026-12-10).** In a field over the read
   limit, the scheduler spells only the caret's paragraph (`CheckScheduler.queuedChunks` returns
   nothing for a windowed read), so a write to another paragraph in the window would never get its
   recheck, and review would wait out the 8 s fallback as the signed design read. Options: wait out
   the 8 s; queue spelling for the written paragraph in a windowed read; end the write as not
   rechecked at that read. Taken: end it as not rechecked, so review closes at once, as for a write
   outside the window, and the paragraph's old issues follow the usual read rules (Decision 3). It
   changes no other behaviour and adds no spelling work. To reverse: queue a background spelling job
   for the written key in a windowed read and keep the write pending until it ends.
2. **Later reads, edits and focus changes while a write is open (plan and spec review,
   2026-12-10).** The signed design ended the write at the first read after it, found the written
   paragraph by its offset alone, and had review compare a rising write number with the one it saw
   last. Reviews found each failing: a recheck waiting for text the user changed again, a stale
   "rechecked" after the caret moved, a line inserted at the offset taken for the written paragraph,
   and a focus round trip or a lagging snapshot taken for the accept's own result. Options: patch
   each case; or state the write in every snapshot, find the paragraph exactly, and name the
   accepted issue. Taken: every snapshot names the accepted issue and states its write as the newest
   read shows it; the paragraph must start at the written offset with exactly the written text;
   anything else is not rechecked, so review closes rather than guess. To reverse: end the write at
   the first read after it and publish a rising number with its outcome, as signed.
3. **The written paragraph's old issues (spec review, 2026-12-10).** The signed design dropped the
   issues still keyed to the written paragraph when no read could recheck it. Five review rounds
   then found that drop working against the scheduler: removing issues without their keys, keys
   forgotten too late for an undo, a forget sent from inside a publish. Options: keep patching the
   drop; or drop nothing and have the scheduler forget the paragraph's old keys at the accept.
   Taken: forget at the accept. The old issues then follow the usual rules, which already drop them
   when a read covers the changed paragraph or the field's length changed (2), and otherwise keep
   them, as any issue outside the window is kept (2). The trade-off, the same as for every
   out-of-window issue: an edit there that keeps the field's length can leave one stale until a read
   shows its paragraph again, and it never writes, because `replace` checks the issue's expected
   text first. An undo is always checked again. To reverse: drop the issues in the read that shows
   the paragraph gone, through that read's own forget.
4. **A written paragraph Skald finishes without a result (Task 4 review and spec review,
   2026-12-10).** The design waited for a result for every chunk of the written paragraph, but some
   paragraphs never get one: spelling off for their language away from the caret, no route on at
   all, a language not detected, a model answer discarded. The write then stayed pending, `checked`
   false and the badge keeping a count with no issue behind it. Options: name each such cause (two
   review rounds each found one more); or decide from Skald's own work. Taken: the write is pending
   while Skald has a check of the written paragraph running or queued (the pipeline's spelling and
   model jobs, the scheduler's model and background queues); once none is, rechecked with a result
   for every chunk, else not rechecked, as in Decision 1, so review closes rather than go on along a
   list Skald did not check. To reverse: keep the write pending until a result arrives, and rely on
   the 8 s fallback.
5. **The empty-paragraph test (Task 4 review, 2026-12-10).** The Tests listed a write that empties
   the field's last paragraph. No write can: a spelling replacement is never empty and a model
   revision that leaves a chunk blank is discarded (`EditGuard`), and `accept` refuses an empty
   write; the case it stood for, a write that leaves no paragraph at its offset, has its test.
   Options: build it with a blank fake guess; or drop it. Taken: drop it, since it would test a
   write Skald never makes. To reverse: add the test with a blank fake guess.
6. **Size and increments (before the final review, 2026-12-10).** The branch held 647 lines of
   non-test code by `change-facts` (added plus deleted, outside the test and design-record folders),
   against the estimate of about 180, past the half-again mark that calls for a split. Most of it
   lay in the scroll probe's check before every event (about 145, estimated 25) and in 22/23 (about
   250, estimated 55). Options: keep one increment; or split 22/23 off. Taken: split, as the rule
   asks: increment 1 holds every other fix with this spec and the plan and merges first; increment 2
   holds 22/23 (the plan's Task 4 with its Step 7) on its own branch, stacked on 1 (see Increments).
   The Mandate's increments line stays as signed. To reverse: merge increment 2's commits into
   increment 1's branch.
7. **The README's summary line (final review, 2026-12-10).** The interview chose a summary line that
   names the Claude opt-in, and the Design said checking runs on the Mac unless Claude is turned on.
   But once a Mac Studio is set up, the panel's text goes to that server, which may be any Ollama or
   OpenAI-compatible address; the README's Features list already says so. Options: keep the line as
   chosen; or name the Studio too. Taken: name it, "on your Mac unless you turn on Claude or set up
   a Mac Studio", since the line is a privacy claim and must hold for every setting; it still names
   the Claude opt-in. To reverse: drop the Studio clause.
8. **A recheck cut short by a reroute or a late edit notice (final review, 2026-12-10).** An app
   activation, a thermal change or a settings change drops the checks in flight, and a late edit
   notice from the app suspends the results; both schedule a new read 0.7 s later. Until that read,
   Decision 4's rule saw no check of the written paragraph left and no result, so review closed;
   or, with only its model check dropped, it saw the spelling result and went on without the model's.
   Options: leave it; hold the write pending while any read newer than the one decided from is due;
   or only while the scheduler owes the field a read that may check it again. Taken: the last. The
   scheduler owes one from an edit, a focus, a resume, a reread or a recheck until the next read. A
   caret move owes none, since what is checked stays checked: holding the write for it would take the
   tick off the badge at every caret move. A reroute that finds no check running and no read in
   flight schedules none, so waiting for one would leave the write pending for good; one that finds
   only a read in flight takes it again, and the write waits for that. A field that cannot be read ends as not rechecked,
   whatever read is owed. A pause ends review itself and holds the rest: while it lasts nothing is
   checked, and a resume owes the field a read. To reverse: decide from the checks running or queued alone, as in Decision 4.
