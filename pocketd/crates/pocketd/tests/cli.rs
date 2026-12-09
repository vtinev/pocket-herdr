use std::process::Command;

#[test]
fn version_prints_semver() {
    let out = Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .arg("version")
        .output()
        .expect("run pocketd");
    let stdout = String::from_utf8(out.stdout).unwrap();
    assert_eq!(stdout, format!("pocketd {}\n", env!("CARGO_PKG_VERSION")));
}

fn serve(session: &str) -> std::process::Output {
    Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .args(["serve", "--session", session])
        .stdin(std::process::Stdio::null())
        .env_remove("POCKET_HC_SOCKET")
        .output()
        .expect("run pocketd")
}

#[test]
fn serve_accepts_a_safe_session_name_and_stops_when_stdin_closes() {
    for ok in ["dev", "my_session-1"] {
        let out = serve(ok);
        assert!(
            out.status.success(),
            "{ok:?}: {}",
            String::from_utf8_lossy(&out.stderr)
        );
    }
}

#[test]
fn serve_refuses_an_unsafe_session_name() {
    for bad in ["../x", "a b", "a/b", ""] {
        let out = serve(bad);
        let err = String::from_utf8_lossy(&out.stderr);
        assert!(!out.status.success(), "{bad:?} must be refused");
        assert!(
            err.contains("session") && !err.contains("unexpected argument"),
            "{bad:?}: {err}"
        );
    }
}
