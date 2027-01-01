#!/usr/bin/env bash
# Launcher of `cantor`. The Unison runtime cannot choose the process exit status, so the program
# (cantor-bin) writes its status to $CANTOR_EXIT_FILE and this launcher exits with it.
#   0 success, 1 build failure, 2 usage error, 3 test failure, 4 interrupted
#
# Two layouts:
#   development  cantor, cantor-bin, cantor-broker, cantor-worker side by side (tools/dev.sh build);
#                the caller sets CANTOR_WORKER_BIN, CANTOR_FRONTEND_CODEBASE and CANTOR_LIB_DIR; the
#                launcher reads CANTOR_UCM_RELEASE from the build's .ucm-release when present.
#   installed    <root>/bin/cantor with <root>/libexec/*, <root>/lib/*.u, <root>/share/codebase and
#                <root>/share/VERSION (tools/package.sh). The launcher checks the UCM version, puts
#                a writable copy of the frontend codebase in the user's cache on first use, and sets
#                the variables above itself (unless the caller has set them). CANTOR_UCM_RELEASE is
#                always the validated UCM release in share/VERSION.
set -u
# The public keys that releases are signed with, one "ssh-ed25519 AAAA..." per line (several during a key
# rotation). While there is none, signatures are not checked. CANTOR_RELEASE_KEYS names a file of keys to
# use instead (a distribution of your own). Never from cantor.toml: the repository that names a release must
# not also name who vouches for it.
release_keys="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICqEr1QD+C6qRgKJLwLOhYXGMrBJzTNEXrAXKRSVRn2X cantor-release"
closure=""
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

sha256_of() { shasum -a 256 "$1" | awk '{print $1}'; }

toml_version() { sed -n 's/^version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$1" | head -n 1; }

# the value of "<platform>" in the [closure] table of a cantor.toml
closure_entry() {
  awk -v p="\"$2\"" '
    /^[[:space:]]*\[/ { inside = ($0 ~ /^[[:space:]]*\[closure\][[:space:]]*$/); next }
    inside && $1 == p && $2 == "=" { v = $3; gsub(/"/, "", v); print v; exit }
  ' "$1"
}

# verify_files <dir> <record> <key> <prefix regex>: the files that the record lists under <key> and the
# prefixes are there with their digests, and there is nothing else there
# (openssl: the files of UCM are a few hundred MB and are hashed on every start)
verify_files() {
  local dir="$1" record="$2" key="$3" prefixes="$4" listed present
  listed="$(awk -v key="$key" -v re="^($prefixes)" '$1 == key && $2 ~ re { sub(/^sha256:/, "", $3); print $3 " *" $2 }' "$record")"
  present="$(cd "$dir" 2>/dev/null && find . ! -type d | sed 's|^\./||' | grep -E "^($prefixes)" | LC_ALL=C sort)"
  [ -n "$listed" ] || { echo "the closure record lists no $key under $prefixes" >&2; return 1; }
  if [ "$present" != "$(printf '%s\n' "$listed" | awk '{print substr($2, 2)}')" ]; then
    echo "$dir does not have the files of its closure record" >&2; return 1
  fi
  if [ "$(cd "$dir" && printf '%s\n' "$present" | tr '\n' '\0' | xargs -0 openssl dgst -sha256 -r 2>/dev/null)" != "$listed" ]; then
    echo "$dir has files that differ from its closure record" >&2; return 1
  fi
}

# the parts of an installed closure that are used on every start
verify_closure() { verify_files "$1/release/cantor-$2" "$1/record" file 'bin/|libexec/|lib/' && verify_files "$1/ucm" "$1/record" ucm-file '.'; }

# what failed verification is moved away, never run and never silently replaced
set_aside() { mv "$1" "$1.rejected.$$" 2>/dev/null && echo "moved aside: $1.rejected.$$" >&2; }

# download <url> <file>
download() { curl -fsSL "$1" -o "$2" || { echo "cannot download $1" >&2; return 1; }; }

# dist_url <version> <file>: {version} in CANTOR_DIST_URL is for places with a directory per release
dist_url() { local base="${CANTOR_DIST_URL//\{version\}/$1}"; printf '%s/%s' "${base%/}" "$2"; }

# verify_signature <file> <url of the file>: the publisher's signature at <url>.sig is one of this file
verify_signature() {
  local file="$1" url="$2" keys="$release_keys" work rc
  if [ -n "${CANTOR_RELEASE_KEYS:-}" ]; then
    keys="$(cat "$CANTOR_RELEASE_KEYS")" || return 1
  elif [ -z "$keys" ]; then
    return 0
  fi
  command -v ssh-keygen >/dev/null || { echo "ssh-keygen (OpenSSH) is needed to verify the signature of a release" >&2; return 1; }
  work="$(mktemp -d)" || return 1
  printf '%s\n' "$keys" | awk '$1 ~ /^(sk-)?(ssh|ecdsa)-/ { print "publisher " $1 " " $2 }' > "$work/signers"
  download "$url.sig" "$work/sig" && ssh-keygen -Y verify -f "$work/signers" -I publisher -n cantor-release -s "$work/sig" < "$file" >/dev/null 2>&1
  rc=$?
  rm -rf "$work"
  [ "$rc" -eq 0 ] || echo "no valid signature of the publisher for $url: not using it" >&2
  return "$rc"
}

# fetch_release <new dir> <digest> <version> <platform> <file for the archive>: the record and the unpacked
# archive in <new dir>, verified against the digest
fetch_release() {
  local tmp="$1" digest="$2" version="$3" platform="$4" packed="$5" name archive want
  name="cantor-$version-$platform.closure"
  download "$(dist_url "$version" "$name")" "$tmp/record" || return 1
  if [ "sha256:$(sha256_of "$tmp/record")" != "$digest" ]; then
    echo "the closure record $name does not match cantor.toml (it has sha256:$(sha256_of "$tmp/record"), pinned is $digest)" >&2; return 1
  fi
  archive="$(awk '$1 == "archive" { print $2 }' "$tmp/record")"
  want="$(awk '$1 == "archive" { sub(/^sha256:/, "", $3); print $3 }' "$tmp/record")"
  case "$archive" in ""|*/*) echo "$name names no archive" >&2; return 1 ;; esac
  download "$(dist_url "$version" "$archive")" "$packed" || return 1
  if [ "$(sha256_of "$packed")" != "$want" ]; then
    echo "$archive does not match its closure record: not installing it" >&2; return 1
  fi
  mkdir "$tmp/release" && tar -C "$tmp/release" -xzf "$packed" || { echo "cannot unpack $archive" >&2; return 1; }
  verify_files "$tmp/release/cantor-$version" "$tmp/record" file 'bin/|libexec/|lib/|share/' || return 1
  archive="$(awk '$1 == "ucm" { print $3 }' "$tmp/record")"
  want="$(awk '$1 == "ucm" { sub(/^sha256:/, "", $4); print $4 }' "$tmp/record")"
  case "$archive" in ""|*/*) echo "$name names no UCM archive" >&2; return 1 ;; esac
  download "$(dist_url "$version" "$archive")" "$packed" || return 1
  if [ "$(sha256_of "$packed")" != "$want" ]; then
    echo "$archive does not match its closure record: not installing it" >&2; return 1
  fi
  mkdir "$tmp/ucm" && tar -C "$tmp/ucm" -xzf "$packed" || { echo "cannot unpack $archive" >&2; return 1; }
  verify_files "$tmp/ucm" "$tmp/record" ucm-file '.'
}

# What `cantor gc` goes by: when the release was last started, and which launchers still run it.
mark_closure() {
  mkdir -p "$1/running" 2>/dev/null && : > "$1/running/$$" && : > "$1/used"
}

# install_closure <dir> <digest> <version> <platform>: <dir> holds the verified release afterwards
install_closure() {
  local dir="$1" digest="$2" version="$3" platform="$4" tmp packed rc
  if [ -d "$dir" ]; then
    if [ "sha256:$(sha256_of "$dir/record" 2>/dev/null)" = "$digest" ] && verify_closure "$dir" "$version"; then return 0; fi
    echo "the installed release of cantor $version failed verification" >&2
    set_aside "$dir"
  fi
  if [ -z "${CANTOR_DIST_URL:-}" ]; then
    echo "cantor $version ($digest) is not installed: set CANTOR_DIST_URL to where releases are published" >&2; return 1
  fi
  mkdir -p "$(dirname "$dir")" || return 1
  tmp="$(mktemp -d "$dir.tmp.XXXXXX")" || return 1
  packed="$(mktemp)" || return 1
  fetch_release "$tmp" "$digest" "$version" "$platform" "$packed"
  rc=$?
  rm -f "$packed"
  if [ "$rc" -ne 0 ]; then rm -rf "$tmp"; return 1; fi
  # one rename: a concurrent installation of the same digest has the same content
  perl -e 'rename($ARGV[0], $ARGV[1]) or exit 1' "$tmp" "$dir" || rm -rf "$tmp"
  [ -x "$dir/release/cantor-$version/bin/cantor" ] || { echo "the archive does not contain cantor-$version/bin/cantor" >&2; return 1; }
}

# pin_closure <cantor.toml> <version>: writes `version` and [closure] from the published records
pin_closure() {
  local toml="$1" version="$2" record new p url entries=""
  [ -n "$toml" ] || { echo "cantor pin: not inside a cantor repository" >&2; return 2; }
  case "$version" in ""|*[!A-Za-z0-9._-]*) echo "usage: cantor pin <version>" >&2; return 2 ;; esac
  [ -n "${CANTOR_DIST_URL:-}" ] || { echo "cantor pin: set CANTOR_DIST_URL to where releases are published" >&2; return 2; }
  record="$(mktemp)" || return 2
  for p in macos-arm64 linux-arm64 linux-x86_64; do
    url="$(dist_url "$version" "cantor-$version-$p.closure")"
    if curl -fsSL "$url" -o "$record" 2>/dev/null; then
      # the digest written here is trusted from now on: check who published the record, and that it is
      # the one asked for (the signature of another release is also valid)
      verify_signature "$record" "$url" || { rm -f "$record"; return 2; }
      if ! grep -qx "cantor $version" "$record" || ! grep -qx "platform $p" "$record"; then
        echo "$url is not the record of cantor $version for $p" >&2; rm -f "$record"; return 2
      fi
      entries="$entries\"$p\" = \"sha256:$(sha256_of "$record")\"
"
    fi
  done
  rm -f "$record"
  [ -n "$entries" ] || { echo "cantor pin: no closure record of $version at $CANTOR_DIST_URL" >&2; return 2; }
  new="$(mktemp)" || return 2
  # top-level keys come before the tables; the old version and [closure] go
  {
    printf 'version = "%s"\n' "$version"
    awk '
      /^[[:space:]]*\[/ { inside = ($0 ~ /^[[:space:]]*\[closure\][[:space:]]*$/); tables = 1 }
      !inside && !(!tables && $0 ~ /^version[[:space:]]*=/)
    ' "$toml"
    printf '\n[closure]\n%s' "$entries"
  } > "$new" && cp "$new" "$toml" || { rm -f "$new"; return 2; }
  rm -f "$new"
  printf 'pinned cantor %s in %s:\n%s' "$version" "$toml" "$entries"
}

bin="$here/cantor-bin"
if [ ! -x "$bin" ] && [ -x "$here/../libexec/cantor-bin" ]; then
  root="$(cd "$here/.." && pwd)"
  bin="$root/libexec/cantor-bin"
  version="$(sed -n 's/^cantor //p' "$root/share/VERSION")"
  ucm_wanted="$(sed -n 's/^ucm //p' "$root/share/VERSION")"
  case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) platform=macos-arm64 ;;
    Linux-aarch64|Linux-arm64) platform=linux-arm64 ;;
    *) platform="$(uname -s | tr 'A-Z' 'a-z')-$(uname -m)" ;;
  esac
  toml=""
  d="$PWD"
  while [ -n "$d" ]; do
    if [ -f "$d/cantor.toml" ]; then toml="$d/cantor.toml"; break; fi
    [ "$d" = "/" ] && break
    d="$(dirname "$d")"
  done
  if [ "${1:-}" = pin ]; then pin_closure "$toml" "${2:-}"; exit $?; fi
  # [closure] in cantor.toml: run exactly the release whose record has that digest, verified
  closure=""
  if [ -n "$toml" ] && grep -q '^[[:space:]]*\[closure\]' "$toml"; then
    wanted="$(toml_version "$toml")"
    digest="$(closure_entry "$toml" "$platform")"
    case "$digest" in
      sha256:*) ;;
      *) echo "cantor.toml has a [closure] table without an entry for $platform: write it with 'cantor pin <version>'" >&2; exit 2 ;;
    esac
    case "${digest#sha256:}" in *[!0-9a-f]*|"") echo "cantor.toml: [closure] has a malformed digest" >&2; exit 2 ;; esac
    case "$wanted" in ""|*[!A-Za-z0-9._-]*) echo "cantor.toml has a [closure] table but no usable version" >&2; exit 2 ;; esac
    closures="${XDG_CACHE_HOME:-$HOME/.cache}/cantor/closures"
    closure="$closures/${digest#sha256:}"
    # marked before verification, so that a concurrent `cantor gc` does not take it away in between
    if [ -d "$closure" ]; then mark_closure "$closure"; fi
    # verified on every start, also when the launcher of the closure is started itself
    install_closure "$closure" "$digest" "$wanted" "$platform" || exit 2
    mark_closure "$closure"
    if [ "$root" != "$(cd "$closure/release/cantor-$wanted" && pwd)" ]; then
      exec "$closure/release/cantor-$wanted/bin/cantor" "$@"
    fi
    # nothing of the closure can be replaced from the environment
    unset CANTOR_WORKER_BIN CANTOR_LIB_DIR CANTOR_FRONTEND_CODEBASE CANTOR_CONTAINMENT_BIN CANTOR_SUPERVISOR_BIN
    export CANTOR_UCM="$closure/ucm/ucm"
    export CANTOR_CLOSURE_DIGEST="$digest" CANTOR_CLOSURE_RECORD="$closure/record"
  else
    unset CANTOR_CLOSURE_DIGEST CANTOR_CLOSURE_RECORD
  fi
  # The repository may pin another version (version = "x" in the cantor.toml of its root): run that one,
  # downloaded from CANTOR_DIST_URL on first use (bazelisk-like). CANTOR_NO_FETCH=1 turns this off; the
  # launched launcher sets it, so a mismatch that remains ends in the pin error of cantor-bin, not in a loop.
  if [ -z "${CANTOR_NO_FETCH:-}" ] && [ -z "$closure" ]; then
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
      case "$pin" in *[!A-Za-z0-9._-]*) echo "cantor.toml has no usable version: $pin" >&2; exit 2 ;; esac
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
        if ! curl -fsSL "$(dist_url "$pin" "$archive")" -o "$tmp/$archive" || ! curl -fsSL "$(dist_url "$pin" "$archive.sha256")" -o "$tmp/$archive.sha256"; then
          echo "cannot download cantor $pin from $CANTOR_DIST_URL ($archive and $archive.sha256)" >&2; rm -rf "$tmp"; exit 2
        fi
        verify_signature "$tmp/$archive.sha256" "$(dist_url "$pin" "$archive.sha256")" || { rm -rf "$tmp"; exit 2; }
        # the signed line also names the archive, so that of another release is not accepted
        want="$(awk -v name="$archive" '$2 == name { print $1 }' "$tmp/$archive.sha256")"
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
  export CANTOR_LIB_DIR="${CANTOR_LIB_DIR:-$root/libexec}"
  if [ -z "${CANTOR_FRONTEND_CODEBASE:-}" ]; then
    cache="${XDG_CACHE_HOME:-$HOME/.cache}/cantor/$version"
    if [ -n "$closure" ]; then cache="$closure/work"; fi
    if [ ! -d "$cache/codebase" ]; then
      if [ -n "$closure" ] && ! verify_files "$root" "$closure/record" file 'share/'; then
        set_aside "$closure"; echo "run the command again to fetch the release" >&2; exit 2
      fi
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
trap 'rm -f "$status_file" ${closure:+"$closure/running/$$"}' EXIT
# build, test and query run in the resident engine of the checkout, unless --no-resident or
# CANTOR_NO_RESIDENT=1 says otherwise. The client does not load the whole of cantor-bin.
program="$bin"
case "${1:-}" in
  build|test|query)
    resident=1
    [ "${CANTOR_NO_RESIDENT:-}" != 1 ] || resident=""
    remaining=$#
    value=""
    while [ "$remaining" -gt 0 ]; do
      argument="$1"
      shift
      remaining=$((remaining - 1))
      # the value of an option may look like one
      if [ -n "$value" ]; then value=""; set -- "$@" "$argument"; continue; fi
      case "$argument" in
        --resident) resident=1 ;;
        --no-resident) resident="" ;;
        --test-arg|--test-filter) value=1; set -- "$@" "$argument" ;;
        *) set -- "$@" "$argument" ;;
      esac
    done
    if [ -n "$resident" ]; then program="$(dirname "$bin")/cantor-client"; fi ;;
esac
# Ctrl-C reaches the launcher and the program. The runtime then ends with 1 and writes no status, so the
# launcher tells an interrupted build from a failed one. (Bash runs the trap when the program has ended.)
interrupted=""
case "${1:-}" in
  build|test|query) trap 'interrupted=1' INT ;;
esac
CANTOR_BIN="$bin" CANTOR_EXIT_FILE="$status_file" "$program" "$@"
rc=$?
if [ -s "$status_file" ]; then rc="$(cat "$status_file")"; fi
if [ -n "$interrupted" ] && [ "$rc" != 0 ]; then exit 4; fi
if [ -s "$status_file" ]; then exit "$rc"; fi
# No status was written: the program was killed or crashed.
if [ "$rc" -gt 128 ]; then exit 4; fi
exit "$rc"
