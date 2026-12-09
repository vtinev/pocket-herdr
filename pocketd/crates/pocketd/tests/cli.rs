use std::process::Command;

#[test]
fn version_prints_semver() {
    let out = Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .arg("version")
        .output()
        .expect("run pocketd");
    let stdout = String::from_utf8(out.stdout).unwrap();
    assert_eq!(stdout, "pocketd 0.1.0\n");
}
