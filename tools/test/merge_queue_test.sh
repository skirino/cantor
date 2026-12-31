#!/usr/bin/env bash
# The rules of tools/merge_queue.sh, on a throwaway repository with a stand-in bd and CI.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

cat >"$tmp/bd" <<'XEOF'
#!/usr/bin/env python3
import json, os, sys
path = os.environ["FAKE_BD"]
issues = json.load(open(path)) if os.path.exists(path) else {}
def issue(i):
    return issues.setdefault(i, {"id": i, "title": "title of " + i, "labels": [], "metadata": {}, "status": "open", "notes": ""})
args = sys.argv[1:]
if args[0] == "list":
    print(json.dumps([v for v in issues.values() if "merge-ready" in v["labels"] and v["status"] == "open"]))
elif args[0] == "show":
    print(json.dumps([issue(args[1])]))
else:
    v = issue(args[1])
    for flag, value in zip(args[2::2], args[3::2]):
        if flag == "--add-label": v["labels"].append(value)
        elif flag == "--remove-label": v["labels"].remove(value)
        elif flag == "--set-metadata": k, x = value.split("=", 1); v["metadata"][k] = x
        elif flag == "--append-notes": v["notes"] += value
    if args[0] == "close": v["status"] = "closed"
    json.dump(issues, open(path, "w"))
XEOF
# fails on a tree with a file `bad`; the files in $tmp make it fail once, fail always or move main
cat >"$tmp/ci.sh" <<'XEOF'
echo run >>"$T/ci-runs"
[ ! -e "$T/broken" ] || exit 1
if [ -e "$T/flaky" ]; then rm "$T/flaky"; exit 1; fi
if [ -e "$T/move" ]; then rm "$T/move"; (cd "$T/repo" && echo x >moved && git add moved && git commit -qm moved); fi
[ ! -e bad ]
XEOF
chmod +x "$tmp/bd"
export T="$tmp" FAKE_BD="$tmp/issues.json" CANTOR_MQ_BD="$tmp/bd" CANTOR_MQ_CI="bash $tmp/ci.sh" CANTOR_MQ_STATE="$tmp/state"

mq() { "$ROOT/tools/merge_queue.sh" "$@"; }
fail() { echo "FAIL: $1" >&2; cat "$tmp/out" >&2 2>/dev/null || true; cat "$FAKE_BD" >&2 2>/dev/null || true; exit 1; }
field() { jq -r ".\"$1\".$2" "$FAKE_BD"; }
closed() { [ "$(field "$1" status)" = closed ] || fail "$1 is not closed"; }
returned() { [ "$(field "$1" status)" = open ] && [ "$(field "$1" 'labels | length')" = 0 ] && field "$1" notes | grep -q "NOT merged" || fail "$1 was not returned"; }
waits() { [ "$(field "$1" status)" = open ] && field "$1" 'labels[]' | grep -qx merge-ready || fail "$1 is not waiting"; }
ci_runs() { if [ -e "$tmp/ci-runs" ]; then wc -l <"$tmp/ci-runs"; else echo 0; fi; }
in_main() { git show "main:$1" >/dev/null 2>&1; }
# branch <name> <file> <content> [from]: a branch with one commit, on the queue as issue i-<name>
branch() {
  git switch -q -c "$1" "${4:-main}"
  mkdir -p "$(dirname "$2")"; echo "$3" >"$2"; git add "$2"
  git commit -qm "$1" -m "Co-Authored-By: someone <s@example.invalid>"
  mq add "i-$1" >/dev/null
  git switch -q main
}
work() { rm -f "$tmp/ci-runs"; mq run >"$tmp/out" 2>&1 || fail "the run failed"; }

git init -q -b main "$tmp/repo"; cd "$tmp/repo"
printf 'one\ntwo\nthree\n' >code; git add code; git commit -qm start

branch a a 1
work
closed i-a; in_main a; [ "$(ci_runs)" = 1 ] || fail "one CI run for one branch"
[ -z "$(git branch --list a mq-integration)" ] || fail "branches are left"
[ "$(git rev-list --count --first-parent main)" = 2 ] || fail "one first-parent commit for a branch"
git log -1 --format=%B main | grep -q "^title of i-a (i-a)$" || fail "commit message"
git log -1 --format=%B main | grep -q "^Co-Authored-By: someone" || fail "trailers are not kept"

# documentation only: no CI
branch doc docs/x.md text
work
closed i-doc; [ "$(ci_runs)" = 0 ] || fail "CI ran for documentation"

# a failure in a batch: the others get in, the one at fault is returned with its branch kept
branch good good 1
branch wrong bad 1
work
closed i-good; returned i-wrong; in_main good; ! in_main bad || fail "a failing branch got into main"
git rev-parse -q --verify wrong >/dev/null || fail "a returned branch was deleted"

# conflicting with each other: the second waits for the first, then is returned
branch left code left
branch right code right
work
closed i-left; waits i-right
work
returned i-right

# stacked on a branch that is merged first: only the rest is applied
branch base code base
branch top code top base
jq '."i-top".labels = []' "$FAKE_BD" >"$tmp/j" && mv "$tmp/j" "$FAKE_BD"
work
closed i-base; mq add i-top top >/dev/null
work
closed i-top; [ "$(git show main:code)" = top ] || fail "stacked branch"

# stacked branches waiting together
branch low code low
branch high code high low
work
closed i-low; closed i-high; [ "$(git show main:code)" = high ] || fail "stacked branches in one run"

# commit <branch> <file> <content>
commit() { git switch -q "$1"; echo "$3" >"$2"; git add "$2"; git commit -qm "$3"; git switch -q main; }
unqueue() { "$tmp/bd" update "$1" --remove-label merge-ready; }

# the parent gets a commit after the child branched from it
branch parent code parent
branch child code child parent
unqueue i-child
commit parent other fix
work
closed i-parent; mq add i-child child >/dev/null
work
closed i-child; [ "$(git show main:code)" = child ] || fail "child of a parent that moved on"

# the child's author merges main after the parent landed
branch first code first
branch second code second first
unqueue i-second
work
git switch -q second; git merge -q --no-edit main >/dev/null || fail "merging main into a stacked branch conflicts"
git switch -q main

# two issues on one branch: one commit that names both
branch shared s 1
mq add i-other shared >/dev/null
work
closed i-shared; closed i-other; [ "$(ci_runs)" = 1 ] || fail "one CI run for a shared branch"
git log -1 --format=%B main | grep -qx "title of i-other (i-other)" || fail "the second issue is not named"
[ -z "$(git branch --list shared)" ] || fail "the shared branch is left"

# a failing shared branch is tried once, not once per issue
branch sharedbad bad 1
mq add i-sharedbad2 sharedbad >/dev/null
branch fine fine 1
work
closed i-fine; returned i-sharedbad; returned i-sharedbad2
# together twice, the bad branch twice and main once, the good one once
[ "$(ci_runs)" = 6 ] || fail "CI runs for a failing shared branch: $(ci_runs)"

# a waiting issue's branch is not replaced; a returned one can get another branch
branch one o 1
git branch -q two-of-one one
! mq add i-one two-of-one >"$tmp/out" 2>&1 || fail "the branch of a waiting issue was replaced"
[ "$(field i-one metadata.merge_branch)" = one ] || fail "the recorded branch changed"
mq add i-one one >/dev/null || fail "adding the same branch again"
mq add i-sharedbad two-of-one >/dev/null || fail "a returned issue takes another branch"
work

# flaky: the second run counts
branch flaky f 1
touch "$tmp/flaky"
work
closed i-flaky; [ "$(ci_runs)" = 2 ] || fail "a failed run is repeated once"

# the CI fails whatever it is given: nobody is blamed
branch env e 1
touch "$tmp/broken"
! mq run >"$tmp/out" 2>&1 || fail "a broken CI must fail the run"
waits i-env; ! in_main e || fail "merged with a broken CI"
rm "$tmp/broken"
work
closed i-env

# main moves during the run: tested again on the new main
branch race r 1
touch "$tmp/move"
work
closed i-race; in_main r; in_main moved; [ "$(ci_runs)" = 2 ] || fail "not tested again after main moved"

# keep-open stays open
branch keep k 1
"$tmp/bd" update i-keep --add-label keep-open
work
in_main k; [ "$(field i-keep status)" = open ] && field i-keep notes | grep -q keep-open || fail "keep-open"

# a label without a branch is left alone
"$tmp/bd" update i-none --add-label merge-ready
work
waits i-none
echo "MERGE QUEUE OK"
