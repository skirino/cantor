pub fn shout(s: &str) -> String {
    s.to_uppercase() + "!"
}
pub const BANNER: &str = include_str!("../data/banner.txt");

#[cfg(test)]
mod tests {
    #[test]
    fn shouts() {
        assert_eq!(super::shout("a"), "A!");
    }
}
pub fn vendored() -> &'static str {
    cantor_vendored_demo::NAME
}
