use std::{env, fs, path::Path};

fn main() {
    let out = env::var("OUT_DIR").unwrap();
    fs::write(Path::new(&out).join("generated.rs"), "pub const GENERATED: &str = \"from build.rs\";\n").unwrap();
    println!("cargo:rustc-cfg=has_generated");
    println!("cargo:rustc-env=BUILD_TAG=tag1");
    println!("cargo:rerun-if-changed=build.rs");
}
