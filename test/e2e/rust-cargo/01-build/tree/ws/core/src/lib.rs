include!(concat!(env!("OUT_DIR"), "/generated.rs"));

pub fn describe() -> String {
    let n = macros::answer!();
    let flag = if cfg!(has_generated) { "cfg set" } else { "cfg missing" };
    format!("{} / {} / {} / {}", util::shout("hello"), GENERATED, n, flag)
}

pub fn details() -> String {
    format!("{} / {} / {} / {} / {}", env!("BUILD_TAG"), macros::table!(), util::BANNER.trim(), util::vendored(), file!())
}
