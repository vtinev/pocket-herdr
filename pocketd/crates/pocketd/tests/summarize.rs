//! `agent.summarize`: the chat log goes to a CLI on this machine through argv and stdin,
//! from an empty folder; nothing from the phone or the log is ever run as a command.

mod common;

use common::*;
use serde_json::{json, Value};
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

const CWD: &str = "/w/sum";

fn assistant_line(uuid: &str, text: &str) -> String {
    json!({"type": "assistant", "uuid": uuid, "timestamp": "2026-12-09T11:35:00.000Z",
        "message": {"role": "assistant", "content": [{"type": "text", "text": text}]}})
    .to_string()
}

/// A phone with an agent on `t1` whose log has two messages, and fake CLIs `claude`
/// (prints what it was given) and `codex` (fails) on the login shell's PATH.
fn phone(dir: &Path, ask: &str) -> (FakeHc, Phone) {
    let bin = dir.join("bin");
    fs::create_dir_all(&bin).unwrap();
    let script = |name: &str, body: &str| {
        let p = bin.join(name);
        fs::write(&p, format!("#!/bin/sh\n{body}\n")).unwrap();
        fs::set_permissions(&p, fs::Permissions::from_mode(0o755)).unwrap();
    };
    script(
        "claude",
        "echo \"argv:$*\"; echo \"cwd:$(pwd)\"; echo 'stdin:'; cat",
    );
    script("codex", "echo 'boom: bad key' >&2; exit 3");
    fs::write(dir.join(".profile"), "export PATH=\"$HOME/bin:$PATH\"\n").unwrap();
    claude_log(
        dir,
        CWD,
        &[
            &user_line("u1", ask),
            &assistant_line("a1", "Fixed the parser."),
        ],
    );
    let hc = FakeHc::start(dir, vec![claude_terminal("t1", CWD, "working")]);
    let mut phone = Phone::start_with(dir, &hc.path, &[("SHELL", "/bin/sh")]);
    phone.hello();
    (hc, phone)
}

fn summarize(phone: &mut Phone, cli: &str, model: &str) -> Value {
    phone.call(
        "agent.summarize",
        json!({"terminal": "t1", "cli": cli, "model": model}),
    )
}

#[test]
fn the_log_reaches_the_cli_on_stdin_from_an_empty_folder() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path(), "fix the parser $(touch pwned) `touch pwned2`");
    let r = summarize(&mut phone, "claude", "haiku");
    let text = r["result"]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("{r}"));
    // Tools off: the log is untrusted text.
    assert!(
        text.contains(
            "argv:-p --tools  --strict-mcp-config --permission-mode dontAsk --model haiku\n"
        ),
        "{text}"
    );
    let cwd = text
        .lines()
        .find_map(|l| l.strip_prefix("cwd:"))
        .expect("cwd line");
    assert_ne!(cwd, CWD);
    assert!(!Path::new(cwd).exists(), "the scratch folder is removed");
    let stdin = text.split("stdin:\n").nth(1).unwrap();
    assert!(stdin.contains("Summarize this coding session"), "{stdin}");
    assert!(
        stdin.contains("User: fix the parser $(touch pwned) `touch pwned2`"),
        "{stdin}"
    );
    assert!(stdin.contains("Agent: Fixed the parser."), "{stdin}");
    assert!(!dir.path().join("pwned").exists());
    assert!(!dir.path().join("pwned2").exists());
    assert!(!Path::new(cwd).join("pwned").exists());
}

#[test]
fn no_model_means_no_model_flag() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path(), "hi");
    let r = summarize(&mut phone, "claude", "");
    let text = r["result"]["text"].as_str().unwrap();
    assert!(
        text.starts_with("argv:-p --tools  --strict-mcp-config --permission-mode dontAsk\n"),
        "{text}"
    );
}

#[test]
fn bad_params_are_refused() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path(), "hi");
    for model in ["$(touch x)", "a b", "x;y", &"m".repeat(65)] {
        let r = summarize(&mut phone, "claude", model);
        assert_eq!(r["error"]["code"], -32602, "{model}: {r}");
    }
    let r = summarize(&mut phone, "rm", "");
    assert_eq!(r["error"]["code"], -32602, "{r}");
    let r = phone.call(
        "agent.summarize",
        json!({"terminal": "nope", "cli": "claude", "model": ""}),
    );
    assert_eq!(r["error"]["code"], -32040, "{r}");
    let r = phone.call("agent.summarize", json!({"cli": "claude"}));
    assert_eq!(r["error"]["code"], -32602, "{r}");
}

#[test]
fn a_failing_cli_says_why_and_a_missing_one_says_so() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path(), "hi");
    let r = summarize(&mut phone, "codex", "");
    assert!(
        r["error"]["message"].as_str().unwrap().contains("bad key"),
        "{r}"
    );
    let r = summarize(&mut phone, "opencode", "");
    assert_eq!(r["error"]["code"], -32602, "{r}");
    assert_eq!(
        r["error"]["message"], "opencode isn't installed on this machine",
        "{r}"
    );
}

#[test]
fn transcript_returns_formatted_messages() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path(), "check the tests");
    let r = phone.call("agent.transcript", json!({"terminal": "t1"}));
    let text = r["result"]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("{r}"));
    assert!(text.contains("User: check the tests"), "{text}");
    assert!(text.contains("Agent: Fixed the parser."), "{text}");
    assert_eq!(r["result"]["truncated"], false);
}

#[test]
fn a_cli_that_writes_a_lot_to_stderr_is_not_cut_off() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path(), "hi");
    // Far past the 4 KiB kept of stderr: a pipe closed at the cap would kill `head` (EPIPE).
    let p = dir.path().join("bin/opencode");
    fs::write(
        &p,
        "#!/bin/sh\ncat >/dev/null\nhead -c 1000000 /dev/zero >&2 || exit 9\necho \"perm:$OPENCODE_PERMISSION\"\n",
    )
    .unwrap();
    fs::set_permissions(&p, fs::Permissions::from_mode(0o755)).unwrap();
    let r = summarize(&mut phone, "opencode", "");
    assert_eq!(r["result"]["text"], r#"perm:{"*":"deny"}"#, "{r}");
}
