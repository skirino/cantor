#[rustversion::since(1.0)]
fn number() -> String {
    itoa::Buffer::new().format(42).to_string()
}

fn main() {
    cfg_if::cfg_if! {
        if #[cfg(unix)] {
            println!("answer {}", number());
        } else {
            println!("elsewhere");
        }
    }
}
