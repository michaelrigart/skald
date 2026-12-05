# One Real Build in the Release Dry-Run Suite (Skald Port) Implementation Plan

**Status:** In progress — PR #4

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Skald's `scripts/tests/test-release-dry-run` does one real signed build instead of seven: scenarios c, d, d2 and i run on the fast build, behind a guard `xcodebuild` that fails any `--fast` scenario reaching a real build.

**Architecture:** A port of one Muninn commit, not a reimplementation. Muninn's change to its suite applies to Skald's line for line; only the names in the surrounding lines differ.

**Tech Stack:** bash 3.2, the suite's stub `xcodebuild`s, `scripts/release` (unchanged).

**Spec (canonical):** Muninn's [`docs/superpowers/specs/2026-12-05-deletion-path-tests-design.md`](https://github.com/michaelrigart/muninn/blob/test/launch-recovery-probe/docs/superpowers/specs/2026-12-05-deletion-path-tests-design.md) in `michaelrigart/muninn` (on `main` once Muninn's PR #9 merges), signed at `bde820fac287a5951ad72f35161f04742af6724e`. This plan is its increment I5 (section 4, "The release dry-run suite", and section 5, "The ports"). Read the spec; this plan lists only Skald's differences.

**Source:** Muninn commit `8c48a0cc4cbee60e30f5369ace427ff601eb8601`, "Run four release scenarios on the fast build behind a real-build guard", which changes only `scripts/tests/test-release-dry-run`.

**Base:** `feat/skald-v1` at `dbb53e3b713f24763bdf73330fe959eec162bad0`; the pull request targets `feat/skald-v1` (Decisions made without you, 1).

## Skald's differences

Measured by diffing Skald's suite against Muninn's at `8c48a0c~1`:

1. **Names.** Skald's suite is Muninn's with `Skald`/`skald` for `Muninn`/`muninn` (repository, temporary directory, app and zip names, cask, tap commit, the changelog fixture's text). None of the lines this change edits carries a name, so the change applies unchanged; only the context lines differ.
2. **No zap check.** Skald's scenario a has no `zap_is_settings_only` helper and none of its four cases. Scenario a is not touched, so this changes nothing here; it only explains why Skald's line numbers are about nine lower than Muninn's and its case count four lower.
3. **Line numbers** (start point): `export PATH="$bin:$PATH"` at 266, `fast_build` at 289, `new_scenario` at 306, `run_release` at 417; scenario c at 697 (`run_release` at 705, 709, 720, 735), d at 739 (743, 773), d2 at 783 (794), i at 1190 (1203).

The stubs, `new_scenario`, `run_release` and the four scenarios are otherwise identical to Muninn's, and `scripts/release` differs from Muninn's only in the same names, so spec decision 4 (a suite that differs around these scenarios) does not arise.

## Global Constraints

- **May touch:** `scripts/tests/test-release-dry-run` and `docs/superpowers/plans/` only. Not `scripts/release`, CI, `CHANGELOG.md` or anything else.
- **No `CHANGELOG.md` entry:** nothing changes for users.
- **Commands:** the suite runs outside the agent sandbox (scenario a signs with the keychain), prefixed with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. A failure inside the sandbox says nothing.
- **Never edit the suite while it runs:** bash reads its script as it goes.
- **Public repository:** no machine-specific paths in any committed file.

## Decisions made without you

1. **Base branch.** In Skald the suite exists only on `feat/skald-v1` (its PR #1 into `main` is still open, and Skald's release PRs #2 and #3 also targeted it). Options: wait for PR #1 and target `main`, or branch from and target `feat/skald-v1`. Taken: `feat/skald-v1`, so the port lands where the suite lives and reaches `main` with PR #1. Reverse: once PR #1 has merged, rebase onto `main` and retarget the pull request.

### Task 1: Baseline

**Depends on:** none

- [ ] **Step 1: Time the suite on the start point.** Before any change to the suite, at `dbb53e3`:
  Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /usr/bin/time -p scripts/tests/test-release-dry-run`
  Expected: `<n> of <n> cases passed`, exit 0. Keep the result line and the `real` time for the pull request.

### Task 2: One real build in the release dry-run suite

**Depends on:** Task 1 (the suite file must not change while the baseline runs)

**Files:**
- Modify: `scripts/tests/test-release-dry-run`

**Interfaces:**
- Consumes: `$fast_build`, `new_scenario <name> [--fast]`, `run_release`, `fail`, `$STUB_DIR`, `$dir`.
- Produces: `$base_path`, `$fast_guard`.

- [ ] **Step 1: Add the guard.** After `export PATH="$bin:$PATH"` set `base_path="$PATH"`. After the `$fast_build` stub add `fast_guard="$work/fast-guard"` with an `xcodebuild` that prints `Xcode stub` for `-version` and otherwise prints `xcodebuild guard: a --fast scenario reached a real build` to stderr, touches `"$STUB_DIR/real-build"` and exits 1. At the start of `new_scenario`, set `PATH="$fast_guard:$base_path"` when `$2` is `--fast` and `PATH="$base_path"` otherwise. At the end of `run_release`, when `"$STUB_DIR/real-build"` exists, remove it and call `fail "$(basename "$dir"): a --fast scenario reached a real build"`. Update `new_scenario`'s comment to say what `--fast` now also does. The text is Muninn's at `8c48a0c`, byte for byte.

- [ ] **Step 2: Move the four scenarios.** `new_scenario resume`, `publish`, `incomplete` and `oldrelease` gain `--fast`; their eight `run_release` calls (c: four, d: two, d2: one, i: one) gain the prefix `PATH="$fast_build:$PATH"`. Assertions stay as they are; if one fails only because the build is a stub, follow spec decision 2 and record it under Decisions made without you.

- [ ] **Step 3: Check the port.** Apply Muninn's diff with the names renamed and compare: `git -C <muninn> show 8c48a0c -- scripts/tests/test-release-dry-run`, renamed with `sed -e 's/Muninn/Skald/g' -e 's/muninn/skald/g'`, must equal this task's diff apart from hunk offsets.

- [ ] **Step 4: Run the suite.**
  Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /usr/bin/time -p scripts/tests/test-release-dry-run`
  Expected: the same `<n> of <n> cases passed` as Task 1, exit 0; keep the `real` time for the pull request.

- [ ] **Step 5: Revert check.** Drop the prefix from d's first `run_release` (`publish`, the bare `run_release` after `new_scenario publish --fast`), run the suite, see `FAIL publish: a --fast scenario reached a real build` and a non-zero exit; restore, and check `git diff` shows only the restored line back as it was.

- [ ] **Step 6: Commit** the script: "Run four release scenarios on the fast build behind a real-build guard".

## Final verification (on the last commit)

- `scripts/tests/test-release-dry-run`, as Task 2 Step 4: `<n> of <n> cases passed`; wall time against Task 1's.
- `/usr/bin/python3 -m unittest discover -s scripts/tests -p 'test_*.py'`: pass (unchanged files; run to record the suite totals).
- `git diff --stat origin/feat/skald-v1...HEAD` names only `scripts/tests/test-release-dry-run` and this plan.
