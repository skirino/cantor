#!/usr/bin/env bash
# Launcher of `cantor`. The Unison runtime cannot choose the process exit status, so the program
# (cantor-bin) writes its status to $CANTOR_EXIT_FILE and this launcher exits with it.
#   0 success, 1 build failure, 2 usage error, 3 test failure, 4 interrupted
#
# Two layouts:
#   development  cantor, cantor-bin, cantor-broker, cantor-worker side by side (scripts/dev.sh build);
#                the caller sets CANTOR_WORKER_BIN, CANTOR_FRONTEND_CODEBASE and CANTOR_LIB_DIR; the
#                launcher reads CANTOR_UCM_RELEASE from the build's .ucm-release when present.
#   installed    <root>/bin/cantor with <root>/libexec/*, <root>/lib/*.u, <root>/share/codebase and
#                <root>/share/VERSION (scripts/package.sh). The launcher checks the UCM version, puts
#                a writable copy of the frontend codebase in the user's cache on first use, and sets
#                the variables above itself (unless the caller has set them). CANTOR_UCM_RELEASE is
#                always the validated UCM release in share/VERSION.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bin="$here/cantor-bin"
if [ ! -x "$bin" ] && [ -x "$here/../libexec/cantor-bin" ]; then
  root="$(cd "$here/.." && pwd)"
  bin="$root/libexec/cantor-bin"
  version="$(sed -n 's/^cantor //p' "$root/share/VERSION")"
  ucm_wanted="$(sed -n 's/^ucm //p' "$root/share/VERSION")"
  # The repository may pin another version (version = "x" in the cantor.toml of its root): run that one,
  # downloaded from CANTOR_DIST_URL on first use (bazelisk-like). CANTOR_NO_FETCH=1 turns this off; the
  # launched launcher sets it, so a mismatch that remains ends in the pin error of cantor-bin, not in a loop.
  if [ -z "${CANTOR_NO_FETCH:-}" ]; then
    pin=""
    d="$PWD"
    while [ -n "$d" ]; do
      if [ -f "$d/cantor.toml" ]; then
        pin="$(sed -n 's/^version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$d/cantor.toml" | head -n 1)"
        break
      fi
      [ "$d" = "/" ] && break
      d="$(dirname "$d")"
    done
    if [ -n "$pin" ] && [ "$pin" != "$version" ]; then
      target="$(uname -s | tr 'A-Z' 'a-z')-$(uname -m)"
      dist="${XDG_CACHE_HOME:-$HOME/.cache}/cantor/dist/$pin-$target"
      other="$dist/cantor-$pin/bin/cantor"
      if [ ! -x "$other" ]; then
        if [ -z "${CANTOR_DIST_URL:-}" ]; then
          echo "this repository requires cantor $pin (this is $version): set CANTOR_DIST_URL to where the archives (cantor-$pin-$target.tar.gz) are published, or install that version" >&2
          exit 2
        fi
        archive="cantor-$pin-$target.tar.gz"
        tmp="$(mktemp -d)"
        if ! curl -fsSL "${CANTOR_DIST_URL%/}/$archive" -o "$tmp/$archive" || ! curl -fsSL "${CANTOR_DIST_URL%/}/$archive.sha256" -o "$tmp/$archive.sha256"; then
          echo "cannot download cantor $pin from $CANTOR_DIST_URL ($archive and $archive.sha256)" >&2; rm -rf "$tmp"; exit 2
        fi
        want="$(awk '{print $1}' "$tmp/$archive.sha256")"
        got="$(shasum -a 256 "$tmp/$archive" | awk '{print $1}')"
        if [ -z "$want" ] || [ "$want" != "$got" ]; then
          echo "the checksum of $archive does not match ($archive.sha256): not installing it" >&2; rm -rf "$tmp"; exit 2
        fi
        mkdir -p "$tmp/x" && tar -C "$tmp/x" -xzf "$tmp/$archive" || { echo "cannot unpack $archive" >&2; rm -rf "$tmp"; exit 2; }
        [ -x "$tmp/x/cantor-$pin/bin/cantor" ] || { echo "$archive does not contain cantor-$pin/bin/cantor" >&2; rm -rf "$tmp"; exit 2; }
        mkdir -p "$(dirname "$dist")"
        rm -rf "$dist"
        mv "$tmp/x" "$dist"
        rm -rf "$tmp"
      fi
      CANTOR_NO_FETCH=1 exec "$other" "$@"
    fi
  fi
  export CANTOR_UCM="${CANTOR_UCM:-$(command -v ucm || true)}"
  if [ -z "$CANTOR_UCM" ]; then
    echo "cantor $version needs UCM $ucm_wanted on the PATH (or CANTOR_UCM)" >&2; exit 2
  fi
  ucm_found="$("$CANTOR_UCM" version 2>/dev/null | sed -n 's/^ucm version: \([^ ]*\).*/\1/p')"
  case "$ucm_wanted" in
    ""|*[[:space:],]*) echo "cantor $version has an invalid UCM release in $root/share/VERSION" >&2; exit 2 ;;
  esac
  if [ "$ucm_found" != "$ucm_wanted" ]; then
    echo "cantor $version needs UCM $ucm_wanted, but $CANTOR_UCM is $ucm_found" >&2; exit 2
  fi
  # Runtime identity comes from the artifact's validated build metadata, never from an execution-time probe.
  export CANTOR_UCM_RELEASE="$ucm_wanted"
  export CANTOR_WORKER_BIN="${CANTOR_WORKER_BIN:-$root/libexec/cantor-worker}"
  export CANTOR_LIB_DIR="${CANTOR_LIB_DIR:-$root/lib}"
  if [ -z "${CANTOR_FRONTEND_CODEBASE:-}" ]; then
    cache="${XDG_CACHE_HOME:-$HOME/.cache}/cantor/$version"
    if [ ! -d "$cache/codebase" ]; then
      mkdir -p "$cache"
      tmp="$(mktemp -d "$cache/codebase.XXXXXX")"
      cp -R "$root/share/codebase/." "$tmp/"
      mv "$tmp" "$cache/codebase" 2>/dev/null || rm -rf "$tmp"
    fi
    export CANTOR_FRONTEND_CODEBASE="$cache/codebase"
  fi
fi
if [ "$bin" = "$here/cantor-bin" ] && [ -f "$here/.ucm-release" ]; then
  ucm_release="$(cat "$here/.ucm-release")"
  case "$ucm_release" in
    ""|*[[:space:],]*) echo "cantor has an invalid UCM release in $here/.ucm-release" >&2; exit 2 ;;
  esac
  export CANTOR_UCM_RELEASE="$ucm_release"
fi
status_file="$(mktemp)"
trap 'rm -f "$status_file"' EXIT
CANTOR_EXIT_FILE="$status_file" "$bin" "$@"
rc=$?
if [ -s "$status_file" ]; then exit "$(cat "$status_file")"; fi
# No status was written: the program was killed or crashed.
if [ "$rc" -gt 128 ]; then exit 4; fi
exit "$rc"
