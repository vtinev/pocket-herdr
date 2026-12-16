//! Starting a new agent: a known agent command or an hc template, in an existing folder,
//! through the person's login shell so it finds the same programs their terminal does.

use std::process::Stdio;
use std::time::Duration;

/// Agents the phone can start, by command; the kind names match the agent kinds.
pub const KNOWN: &[(&str, &str)] = &[
    ("claude", "Claude Code"),
    ("codex", "Codex"),
    ("agy", "Antigravity"),
    ("opencode", "OpenCode"),
    ("omp", "omp"),
    ("pi", "pi"),
    ("gemini", "Gemini"),
];

/// The login shell, or `sh` when none is set.
pub fn shell() -> String {
    std::env::var("SHELL")
        .ok()
        .filter(|s| s.starts_with('/'))
        .unwrap_or_else(|| "/bin/sh".into())
}

/// Which of [`KNOWN`] the login shell finds. The script is fixed: no name from the phone
/// is ever part of it. An interactive login shell may print a banner, so only exact
/// known names count.
pub async fn installed() -> Vec<&'static str> {
    static FOUND: std::sync::Mutex<Vec<&'static str>> = std::sync::Mutex::new(Vec::new());
    // The login shell is slow: asked once per pocketd session (an empty answer, which may
    // be a timeout, is asked again).
    let known = FOUND.lock().map(|f| f.clone()).unwrap_or_default();
    if !known.is_empty() {
        return known;
    }
    let found = installed_now().await;
    if let Ok(mut f) = FOUND.lock() {
        f.clone_from(&found);
    }
    found
}

async fn installed_now() -> Vec<&'static str> {
    let names: Vec<&str> = KNOWN.iter().map(|k| k.0).collect();
    let script = format!(
        "for c in {}; do command -v \"$c\" >/dev/null 2>&1 && echo \"pocket-found:$c\"; done",
        names.join(" ")
    );
    let child = tokio::process::Command::new(shell())
        .args(["-lic", &script])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .stdout(Stdio::piped())
        .kill_on_drop(true)
        .output();
    let Ok(Ok(out)) = tokio::time::timeout(Duration::from_secs(15), child).await else {
        return Vec::new();
    };
    let text = String::from_utf8_lossy(&out.stdout);
    names
        .into_iter()
        .filter(|n| {
            text.lines()
                .any(|l| l.trim() == format!("pocket-found:{n}"))
        })
        .collect()
}

/// `argv` for hc: the login shell runs the command named by `$0`, so the name is an
/// argument, never part of the script.
pub fn agent_argv(command: &str) -> Vec<String> {
    vec![shell(), "-lic".into(), "exec \"$0\"".into(), command.into()]
}
