# Test scripts that reuse the tree of an e2e case need what tools/test/e2e.sh adds to it.
_e2e_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../test/e2e" && pwd)"
# the downloads are shared with the e2e runner; set when sourced, so that a script's processes all see it
export CANTOR_FETCH_CACHE="${CANTOR_FETCH_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-dev/fetch}"

# add_shell_tools <case> <repository>: the pins of the shell tool bundle and, for a `seeded` case without
# one of its own, the root BUILD.u that declares it.
add_shell_tools() {
  local marker="$_e2e_dir/$1/shell-tools" repo="$2" pins="$_e2e_dir/shell-tools.mise.lock"
  [ -f "$marker" ] || return 0
  if grep -qx seeded "$marker" && [ ! -e "$repo/BUILD.u" ]; then cp "$_e2e_dir/shell-tools.BUILD.u" "$repo/BUILD.u"; fi
  if [ ! -e "$repo/mise.lock" ]; then cp "$pins" "$repo/mise.lock"
  elif ! grep -q 'robxu9/bash-static' "$repo/mise.lock"; then sed -n '/^\[/,$p' "$pins" >>"$repo/mise.lock"
  fi
}
