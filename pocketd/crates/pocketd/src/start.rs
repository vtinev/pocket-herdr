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

/// `argv` that runs the POSIX `script` under `/bin/sh -c`, started from the person's login
/// shell (`flags`: `-lc`, or `-lic` to read its interactive rc files too) so it sees the same
/// PATH and variables their terminal does. The login shell may not speak POSIX (fish), so it
/// is given only `exec /bin/sh -c '<script>' '<arg>'...`, which every shell reads the same:
/// each part single-quoted, `script`'s `$0` and `$@` are `args`. `None` when a part holds a
/// `'` or a `\`, which a single-quoted word cannot carry the same way in sh and fish.
pub fn login_sh(flags: &str, script: &str, args: &[&str]) -> Option<Vec<String>> {
    let mut line = String::from("exec /bin/sh -c");
    for part in std::iter::once(script).chain(args.iter().copied()) {
        if part.contains(['\'', '\\']) {
            return None;
        }
        line.push_str(" '");
        line.push_str(part);
        line.push('\'');
    }
    Some(vec![shell(), flags.to_string(), line])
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
    let Some(argv) = login_sh("-lic", &script, &[]) else {
        return Vec::new();
    };
    let child = tokio::process::Command::new(&argv[0])
        .args(&argv[1..])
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

/// `argv` for hc: `sh` from the login shell runs the command named by `$0`, so the name is
/// an argument, never part of the script. `None` for a name [`login_sh`] cannot quote.
pub fn agent_argv(command: &str) -> Option<Vec<String>> {
    login_sh("-lic", "exec \"$0\"", &[command])
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Runs `argv` with `$SHELL` as `login` and returns what it printed.
    fn run(login: &str, argv: &[String]) -> String {
        assert_eq!(argv[0], shell());
        let out = std::process::Command::new(login)
            .args(&argv[1..])
            .env("HOME", std::env::temp_dir())
            .output()
            .unwrap();
        String::from_utf8_lossy(&out.stdout).into_owned()
    }

    #[test]
    fn the_login_shell_only_execs_sh_with_quoted_parts() {
        let argv = login_sh("-lc", "printf '%s|' \"$0\" \"$@\"", &["a"]);
        assert_eq!(argv, None, "a quote in the script is refused");
        let argv = login_sh(
            "-lc",
            "exec \"$0\" \"$@\"",
            &["printf", "%s|", "$(x) `y` $z;"],
        )
        .unwrap();
        assert_eq!(argv[1], "-lc");
        assert_eq!(
            argv[2],
            "exec /bin/sh -c 'exec \"$0\" \"$@\"' 'printf' '%s|' '$(x) `y` $z;'"
        );
        assert_eq!(login_sh("-lc", "exec \"$0\"", &["it's"]), None);
        assert_eq!(login_sh("-lc", "exec \"$0\"", &["a\\b"]), None);
    }

    #[test]
    fn arguments_arrive_verbatim_whatever_the_login_shell() {
        let dir = tempfile::tempdir().unwrap();
        let canary = dir.path().join("pwned");
        let evil = format!("$(touch {0}) `touch {0}` ; touch {0}", canary.display());
        let argv = login_sh("-lc", "exec \"$0\" \"$@\"", &["printf", "%s|", &evil, ""]).unwrap();
        // fish is not POSIX; the same line must work there too when it is installed.
        for login in [
            "/bin/sh",
            "/bin/bash",
            "/usr/bin/zsh",
            "/usr/bin/fish",
            "/bin/fish",
        ] {
            if !std::path::Path::new(login).exists() {
                continue;
            }
            assert_eq!(run(login, &argv), format!("{evil}||"), "{login}");
            assert!(!canary.exists(), "{login}");
        }
    }

    #[test]
    fn an_agent_starts_through_sh() {
        let argv = agent_argv("claude").unwrap();
        assert_eq!(argv[1], "-lic");
        assert_eq!(argv[2], "exec /bin/sh -c 'exec \"$0\"' 'claude'");
    }
}
