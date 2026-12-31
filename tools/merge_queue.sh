#!/usr/bin/env bash
# The merge queue (docs/development/dev-workflow.md#merge-queue): the waiting topic branches are merged onto
# `main` (one merge commit each), tested together with the full CI, and `main` is fast-forwarded only to what has passed.
#
#   tools/merge_queue.sh add <issue> [branch]   put a finished branch (default: the current one) on the queue
#   tools/merge_queue.sh list                   what is waiting
#   tools/merge_queue.sh run                    work the queue once
#   tools/merge_queue.sh loop [seconds]         work it again and again (default: every 600 s)
#
# CANTOR_MQ_BD (default: bd) and CANTOR_MQ_CI (default: tools/ci.sh, run in the integration worktree) are
# replaced by the test.
set -euo pipefail

BD="${CANTOR_MQ_BD:-bd}"
CI="${CANTOR_MQ_CI:-tools/ci.sh}"
BRANCH=mq-integration
STATE="${CANTOR_MQ_STATE:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-dev/merge-queue}"

die() { echo "merge queue: $*" >&2; exit 1; }
say() { echo "$(date '+%F %T')  $*"; }

# the checkout that has `main`: where bd and the fast-forward run, from whichever worktree this was started
main_worktree() {
  git worktree list --porcelain | awk '/^worktree / { w = substr($0, 10) } $0 == "branch refs/heads/main" { print w }'
}

checked_out() { git worktree list --porcelain | grep -qx "branch refs/heads/$1"; }

waiting() { # lines of <order> <id> <branch or -> <keep-open: 0|1>, oldest branch first
  local id branch keep time json
  json="$("$BD" list --label merge-ready --json)" || die "bd list failed"
  jq -r '(if type == "object" then .data else . end)[]
         | [.id, (.metadata.merge_branch // "-"), (if (.labels | index("keep-open")) then 1 else 0 end)] | @tsv' <<<"$json" |
    while IFS=$'\t' read -r id branch keep; do
      time=0
      # (within one second a branch still comes before those stacked on it: it has fewer commits)
      if [ "$branch" != - ] && git rev-parse -q --verify "refs/heads/$branch" >/dev/null; then
        time="$(git log -1 --format=%ct "refs/heads/$branch")$(printf %06d "$(git rev-list --count "main..refs/heads/$branch")")"
      fi
      printf '%s\t%s\t%s\t%s\n' "$time" "$id" "$branch" "$keep"
    done | sort -n -k1,1 -k2,2
}

title_of() { "$BD" show "$1" --json | jq -r '(if type == "object" then .data else . end) | if type == "array" then .[0] else . end | .title'; }

add() {
  local id="${1:?usage: merge_queue.sh add <issue> [branch]}" branch="${2:-$(git branch --show-current)}"
  case "$branch" in "" | main) die "name the topic branch" ;; esac
  git rev-parse -q --verify "refs/heads/$branch" >/dev/null || die "no branch $branch"
  local dir current; dir="$(main_worktree)"
  # an issue has one branch: replacing it while it waits would drop the other one without a word
  current="$(cd "${dir:-.}" && "$BD" show "$id" --json | jq -r '(if type == "object" then .data else . end)
    | if type == "array" then .[0] else . end | select((.labels // []) | index("merge-ready")) | .metadata.merge_branch // empty')"
  [ -z "$current" ] || [ "$current" = "$branch" ] ||
    die "$id already waits with branch $current. File another issue for $branch, or take $id off first: bd update $id --remove-label merge-ready"
  (cd "${dir:-.}" && "$BD" update "$id" --set-metadata "merge_branch=$branch" --add-label merge-ready)
}

# take a branch off the queue and say why in its issue
give_back() { # id reason
  say "returned $1: $2"
  "$BD" update "$1" --remove-label merge-ready --append-notes "Merge queue, $(date +%F): NOT merged. $2" >/dev/null
}

merged_tree() { # onto tip: the tree, or the conflicted files and failure
  git merge-tree --write-tree --name-only --no-messages "$1" "$2"
}

# Merges the entries onto main, to be tested in the integration worktree. Sets `merged` (entries with their
# commits). Merge commits, not squashes: git then knows what a branch stacked on a merged one already has.
integrate() { # entry...
  local entry other time id branch keep tip onto tree out message trailers other_id other_branch
  onto="$start"
  merged=()
  for entry in "$@"; do
    IFS=$'\t' read -r time id branch keep <<<"$entry"
    tip="$(git rev-parse "refs/heads/$branch")"
    if ! out="$(merged_tree "$onto" "$tip")"; then
      # one that fits main alone waits: the branches before it may not pass
      if [ "$onto" != "$start" ] && merged_tree "$start" "$tip" >/dev/null; then
        say "$id waits: it conflicts with a branch before it"
      else
        give_back "$id" "Branch $branch conflicts with main $(git rev-parse --short "$start") in: $(tail -n +2 <<<"$out" | paste -sd' ' -). Merge main into the branch and add it again."
      fi
      continue
    fi
    tree="$(head -n 1 <<<"$out")"
    if [ "$tree" != "$(git rev-parse "$onto^{tree}")" ]; then
      message=""
      for other in "$@"; do # every issue of this branch is named: it gets one commit
        IFS=$'\t' read -r _ other_id other_branch _ <<<"$other"
        [ "$other_branch" != "$branch" ] || message+="$(title_of "$other_id") ($other_id)"$'\n'
      done
      trailers="$(git log --format='%(trailers:key=Co-Authored-By)' "$onto..$tip" | sed '/^$/d' | sort -u)"
      [ -z "$trailers" ] || message+=$'\n'"$trailers"
      onto="$(git commit-tree "$tree" -p "$onto" -p "$tip" -m "$message")"
    fi
    merged+=("$time"$'\t'"$id"$'\t'"$branch"$'\t'"$keep"$'\t'"$tip"$'\t'"$onto")
  done
  result="$onto"
}

docs_only() { # commit
  ! git diff --name-only --no-renames "$start" "$1" | grep -qvE '^docs/|^[^/]*\.md$'
}

integration_dir() { echo "$(dirname "$main_dir")/$(basename "$main_dir")-worktrees/merge-queue"; }

remove_integration() {
  if [ -e "$(integration_dir)" ]; then git worktree remove --force "$(integration_dir)"; fi
  git worktree prune
  git branch -q -D "$BRANCH" 2>/dev/null || true
}

# The full CI on a commit, run again once if it fails (a flaky test). Sets `verified` and `log`.
passes() { # commit
  remove_integration
  git worktree add -q -b "$BRANCH" "$(integration_dir)" "$1" || die "cannot make the integration worktree"
  log="$STATE/ci-$(date +%Y%m%d-%H%M%S)-$$-$((runs += 1)).log"
  verified="full tools/ci.sh CI OK on the merged tree"
  say "testing $(git rev-parse --short "$1") (log: $log)"
  # (descriptor 8 is the queue's lock: a process that the CI leaves behind must not keep it)
  if (cd "$(integration_dir)" && $CI) >"$log" 2>&1 8>&-; then return 0; fi
  say "CI failed; running it once more"
  mv "$log" "$log.first"
  verified+=" (on the second run)"
  (cd "$(integration_dir)" && $CI) >"$log" 2>&1 8>&-
}

finish() { # how-it-was-verified
  local entry time id branch keep tip commit short still done_branches=""
  for entry in "${merged[@]}"; do
    IFS=$'\t' read -r time id branch keep tip commit <<<"$entry"
    short="$(git rev-parse --short "$commit")"
    if [ "$(git rev-parse "refs/heads/$branch")" != "$tip" ]; then
      give_back "$id" "Only branch $branch up to $(git rev-parse --short "$tip") is in main ($short): it got more commits during the run. Add it again."
      continue
    fi
    done_branches+="$branch"$'\n'
    "$BD" update "$id" --remove-label merge-ready >/dev/null
    if [ "$keep" = 1 ]; then
      "$BD" update "$id" --append-notes "Merge queue: in main $short; $1. Left open (keep-open)." >/dev/null
    elif ! "$BD" close "$id" --reason "In main $short. Verified by the merge queue: $1." >/dev/null; then
      say "could not close $id (its change is in main as $short)"
    fi
    say "merged $id ($branch) as $short"
  done
  # only now: several issues may share a branch, also one that was added during this run
  still="$(waiting | cut -f3)"
  for branch in $(sort -u <<<"$done_branches"); do
    if grep -qxF "$branch" <<<"$still"; then say "kept branch $branch: an issue still waits for it"
    elif checked_out "$branch"; then say "kept branch $branch: a worktree has it"
    else git branch -q -D "$branch"; fi
  done
}

# Tests the entries together and moves main. Branches that fail together are then tried one by one.
attempt() { # entry...
  local tries entry branch branches group branch_log
  for tries in 1 2 3; do
    start="$(git rev-parse refs/heads/main)"
    integrate "$@"
    [ "${#merged[@]}" -gt 0 ] || return 0
    set -- "${merged[@]%$'\t'*$'\t'*}"
    if [ "$result" = "$start" ]; then finish "already in main"; return 0; fi
    if docs_only "$result"; then
      verified="documentation only, merged without CI"
    elif ! passes "$result"; then
      branches="$(printf '%s\n' "$@" | cut -f3 | awk '!seen[$0]++')"
      if [ "$(wc -l <<<"$branches")" -gt 1 ]; then
        say "CI failed twice; trying the branches one by one"
        for branch in $branches; do
          group=()
          for entry in "$@"; do [ "$(cut -f3 <<<"$entry")" != "$branch" ] || group+=("$entry"); done
          attempt "${group[@]}"
        done
        return 0
      fi
      branch_log="$log"
      # no branch is blamed for what fails without it (docker is down, a full disk, ...)
      passes "$start" || die "the CI fails on main itself: nothing was returned (log: $log)"
      for entry in "$@"; do
        give_back "$(cut -f2 <<<"$entry")" "The full CI failed twice with this branch on main $(git rev-parse --short "$start"), which passes without it. Log: $branch_log. Last lines: $(tail -n 5 "$branch_log")"
      done
      return 0
    fi
    if [ "$(git rev-parse refs/heads/main)" != "$start" ]; then say "main moved; testing again"; continue; fi
    git -C "$main_dir" merge -q --ff-only "$result" || die "cannot fast-forward $main_dir (uncommitted changes there?)"
    finish "$verified"
    return 0
  done
  say "main moved during 3 runs; leaving the queue for the next time"
}

run() {
  main_dir="$(main_worktree)"
  [ -n "$main_dir" ] || die "no worktree has main checked out"
  cd "$main_dir"
  mkdir -p "$STATE"
  runs=0
  exec 8>>"$STATE/lock"
  python3 -I -c 'import fcntl; fcntl.flock(8, fcntl.LOCK_EX | fcntl.LOCK_NB)' 2>/dev/null || { say "another run is working the queue"; return 0; }
  local entries=() time id branch keep line listed
  listed="$(waiting)" || exit 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    IFS=$'\t' read -r time id branch keep <<<"$line"
    if [ "$branch" = - ]; then say "skipped $id: no branch recorded (tools/merge_queue.sh add $id <branch>)"; continue; fi
    if ! git rev-parse -q --verify "refs/heads/$branch" >/dev/null; then give_back "$id" "There is no branch $branch."; continue; fi
    entries+=("$line")
  done <<<"$listed"
  [ "${#entries[@]}" -gt 0 ] || return 0
  attempt "${entries[@]}"
  remove_integration
}

main() {
  local command="${1:-}"
  [ "$#" -eq 0 ] || shift
  case "$command" in
    add) add "$@" ;;
    list) local dir; dir="$(main_worktree)"; cd "${dir:-.}" && waiting | awk -F'\t' '{ print $2 "  " $3 ($4 == 1 ? "  (keep-open)" : "") }' ;;
    run) run ;;
    loop)
      local seconds="${1:-600}" script
      script="$(main_worktree)/tools/merge_queue.sh"
      # (each pass is a new process: it takes up a new version of this script once it is in main)
      while true; do "$script" run || say "the run failed"; sleep "$seconds"; done ;;
    *) sed -n '2,11s/^# \{0,1\}//p' "${BASH_SOURCE[0]}" >&2; exit 2 ;;
  esac
}

main "$@"
