#!/usr/bin/env bash
# Spike (cantor-r2q0): the rust-workspace fixture with cases that stress input enumeration, built by cargo
# through the shim. Usage: rust.sh <dir> <dev|release>
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$HERE/../../../.."
dir="$1"; profile="$2"
rm -rf "$dir"; mkdir -p "$dir/log"
cp -R "$ROOT/test/e2e/rust-workspace/01-build-all/tree/ws" "$dir/ws"
cd "$dir/ws"
# a file outside src/
mkdir util/data && echo banner >util/data/banner.txt
echo 'pub const BANNER: &str = include_str!("../data/banner.txt");' >>util/src/lib.rs
# an environment variable that only the build script names
sed -i 's|println!("cargo:rustc-cfg=has_generated");|&\n    println!("cargo:rustc-env=BUILD_TAG=tag1");|' core/build.rs
# paths of the source in the binary
# (PROBE_NO_PATH_ENV=1 leaves out the one path that no flag of the compiler rewrites: one read through env!)
manifest='env!("CARGO_MANIFEST_DIR")'
if [ -n "${PROBE_NO_PATH_ENV:-}" ]; then manifest='""'; fi
echo "pub fn whereami() -> String { format!(\"{} {} {}\", env!(\"BUILD_TAG\"), $manifest, file!()) }" >>core/src/lib.rs
sed -i 's|println!("{}", core_lib::describe());|&\n    println!("{}", core_lib::whereami());|' app/src/main.rs
# a proc macro that reads a file of the crate that calls it, without telling the compiler
echo 'from table' >core/table.txt
cat >>macros/src/lib.rs <<'RS'

#[proc_macro]
pub fn table(_input: TokenStream) -> TokenStream {
    let dir = std::env::var("CARGO_MANIFEST_DIR").unwrap();
    let text = std::fs::read_to_string(format!("{dir}/table.txt")).unwrap();
    format!("{:?}", text.trim()).parse().unwrap()
}
RS
echo 'pub const TABLE: &str = macros::table!();' >>core/src/lib.rs
flags=()
if [ "$profile" = release ]; then flags+=(--release); fi
RUSTC="$(rustc --print sysroot)/bin/rustc" RUSTC_WRAPPER="$HERE/../shim.py" SHIM_LOG="$dir/log" \
  CARGO_INCREMENTAL=0 cargo build -q -j 1 "${flags[@]}"
