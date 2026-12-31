# cantor-build

## Shell environment (GNU tools)

- GNU tools are installed via Homebrew and their `gnubin` directories are at the front of
  `PATH` (see `GNU_TOOLS_PATH_LINE` in `setup.sh`, and the Brewfile). Therefore `sed`, `find`,
  `tar`, `ls` etc. resolve to the GNU versions, NOT the macOS-default BSD versions — also
  in non-interactive shells spawned by coding agents.
- Always use GNU syntax in shell commands. Typical pitfall: do NOT write BSD-style
  `sed -i '' 's/.../.../'` (with GNU sed the empty string is parsed as the script and the
  command fails on the next operand). Use `sed -i 's/.../.../'` or `sed -i.bak ...` instead.
  GNU-only options of `find` / `tar` / `grep` etc. are safe to use.

## Docs layout (spec / design)

- `docs/spec/` is the authoritative source for *what* (intended behaviour and requirements). `docs/design/` is *how* (API shapes, types and field layout, execution forms, backend candidates) and has the same area layout as `spec/`. Operating rules are in `docs/design/README.md`.
- Do not write the means of realisation in a spec. A design is examined after its spec is settled.
- Documentation is written in English.

## Code comments

- Do NOT write *what* comments that merely restate what the code does — they add maintenance
  cost. *Why* comments (rationale, constraints, workarounds) are welcome as before.

## Worktrees and topic branches

- Make code changes in a temporary git worktree, not in the main repo checkout. Create it
  from `main` branch (or a branch that contains necessary changes for the work) at
  `../cantor-build-worktrees/<topic>` (sibling of the repo root; never inside the repo, e.g.
  under `.worktrees/` which confuses pants), with a topic branch named after the task. When
  addressing review feedback from a human, also create a fresh temporary worktree instead of
  reusing the old one.
- Before committing on a topic branch run `tools/ci.sh --fast` (documentation-only changes need no CI).
  A finished branch is not merged into `main` on its own: put it on the queue with
  `tools/merge_queue.sh add <id>`, remove the worktree, keep the branch, and take the next issue.
  Branches reach `main` through the [merge queue](docs/development/dev-workflow.md#merge-queue).
- Commit freely and often on topic branches; do not leave the worktree dirty, because
  uncommitted diffs are invisible to humans unless they enter the worktree. Add new commits
  instead of amending old ones — the history of a topic branch is kept in `main` under its merge commit.
- When the work is done, propagate the changes to other branches if needed, then remove the
  worktree. A branch whose change is not in `main` yet is kept; once it is in `main`, delete it. Do
  this proactively on your own, without waiting for a human instruction.

## Git repository

- We currently have no remote origin for this git repository. Just stick with the local repo.

## Task & Memory Management (Beads)

This repository uses **bd (beads)** for issue tracking. Run `bd prime` to see full workflow context
and commands.

**Architecture summary of bd:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your
git remote; `.beads/issues.jsonl` is a passive export. See
<https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md> for details and
anti-patterns.

**Rules:**

- If a required sync or push is blocked, stop and report the exact command and error.
- Use `bd remember` for persistent knowledge — do NOT use MEMORY.md files

### Spec linkage and verification

- Do not write implementation status such as `unimplemented`, `partial`, or `implemented` in
  normative specs. Keep the spec authoritative for intended behavior, and track execution in bd.
- For implementation (`feature` / `task`), `spike`, and `bug` issues related to a spec, set the
  primary spec with `--spec-id "<path>"`. Put any additional spec references in the description.
  Closing an issue means that its own scope is complete, not that the entire linked spec is
  implemented or verified.
- Set `--acceptance` criteria and, when closing the issue, record the verification performed and
  the covered scope in the close reason or notes. If only part of the intended scope is complete,
  create and link a follow-up issue for the remainder instead of treating the partial result as
  full spec compliance.

### Core Workflow

This protocol applies when handling a beads-managed task. It is subordinate to explicit instructions
from e.g. user.

1. **Start of Session (Find Work):**
   - Run `bd ready --json` to find unblocked tasks ready for execution.

   - Pick the highest-priority task and inspect its full context using `bd show <id> --json`.

   - Mark the task as active before writing code: `bd update <id> --claim`.

   - Create a temporary worktree and topic branch for the task (see "Worktrees and topic
     branches" above).

2. **During Work (Capture Findings):**
   - If you discover bugs, edge cases, or follow-up refactoring while working, do NOT derail the
     current task.
   - Create a new issue immediately: `bd create "<title>" -t <bug|task|feature> -p <0-4> --json`.
   - Link dependencies if the new issue blocks current work: `bd dep add <blocked-id> <blocker-id>`.
   - Commit your work on the topic branch as you go (see "Worktrees and topic branches"
     above).
3. **End of Session (Hand-off & Sync):**
   - If stopping mid-task, update the issue notes with current progress, modified files, and the
     exact next step so the next agent session can resume seamlessly.
   - When finished, close the task with a clear summary of changes:
     `bd close <id> --reason "<summary of implementation & verification>"`. A task that changes files
     is closed only when the change is in `main`: until then put it on the merge queue
     (`tools/merge_queue.sh add <id>`, which closes it) and note what was verified.
   - Sync the database if remote sync is configured: `bd dolt push`.
   - If you obtain an insight that is valuable across other tasks during the work, create or update
     the beads-managed memory by `bd remember` with an explicit `--key`.
   - Remove the worktree (see "Worktrees and topic branches" above).
