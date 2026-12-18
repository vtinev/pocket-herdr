//! `agent.summarize`: the agent's chat log, summarized by a CLI installed on this machine.
//! Argv only, through `sh` from the login shell; the log goes on stdin, never into a string
//! run by a shell, and the CLI starts in an empty directory with its tools turned off: the
//! log and the project files are untrusted text, and a prompt inside them must not be able
//! to run anything.

use crate::child::{kill_group, read_capped};
use crate::wire_io::*;
use agents::{ChatEvent, Role, ToolStatus};
use serde_json::{json, Value};
use std::process::Stdio;
use std::time::Duration;
use tokio::io::AsyncWriteExt;
use tokio::process::Command;

const PROMPT: &str = "Summarize this coding session for someone checking in from their phone. Reply with two short markdown bullet lists, at most 5 bullets each: **Done** (what was finished) and **Still going** (what is in progress or left). No preamble.";
const ASK_PROMPT: &str = "Answer the user's question about their coding project using ONLY the read-only project context below. Be concise, use short markdown, and cite file paths when relevant. If the context does not contain the answer, say so honestly.";
const LOG_CHARS: usize = 24_000;
pub const TRANSCRIPT_DEFAULT_CHARS: usize = 12_000;
pub const TRANSCRIPT_MIN_CHARS: usize = 1_000;
pub const TRANSCRIPT_MAX_CHARS: usize = 24_000;
const TIMEOUT: Duration = Duration::from_secs(120);
const MAX_OUT: usize = 64 * 1024;
const MAX_ERR: usize = 4 * 1024;

/// Refuses a cli or model that is not one of the allowed shapes.
pub fn check(cli: &str, model: &str) -> Result<(), RpcError> {
    if !matches!(cli, "claude" | "codex" | "opencode") {
        return Err(RpcError::new(
            INVALID_PARAMS,
            "cli: claude, codex or opencode",
        ));
    }
    let ok = model.len() <= 64
        && model
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || "._:/-".contains(c));
    if !ok {
        return Err(RpcError::new(INVALID_PARAMS, "model: not a model name"));
    }
    Ok(())
}

/// A tool call's title is cut to this many characters in the log.
const TOOL_TITLE_CHARS: usize = 200;

/// The chat as `User:` / `Agent:` lines, each tool call with how it ended and each event
/// (a stop, a compaction), the last `max_chars` characters, plus whether earlier
/// characters were dropped. Without the calls and events a model reads the agent's
/// promises ("it runs in the background") as what happened.
pub fn log_text_capped(events: &[ChatEvent], max_chars: usize) -> (String, bool) {
    let text: String = events
        .iter()
        .filter_map(|e| match e {
            ChatEvent::Message { role, text, .. } => {
                let who = if *role == Role::User { "User" } else { "Agent" };
                Some(format!("{who}: {text}\n\n"))
            }
            ChatEvent::Tool { title, status, .. } => {
                let how = match status {
                    ToolStatus::Ok => "done",
                    ToolStatus::Error => "failed or stopped",
                    ToolStatus::Running => "still running",
                };
                let title: String = title.chars().take(TOOL_TITLE_CHARS).collect();
                Some(format!("Tool: {title} ({how})\n\n"))
            }
            ChatEvent::Notice { text, .. } => Some(format!("Event: {text}\n\n")),
            _ => None,
        })
        .collect();
    let total = text.chars().count();
    let skip = total.saturating_sub(max_chars);
    (text.chars().skip(skip).collect(), skip > 0)
}

/// The messages of the chat as `User:` / `Agent:` lines, the last 24 000 characters.
pub fn log_text(events: &[ChatEvent]) -> String {
    log_text_capped(events, LOG_CHARS).0
}

/// The CLI's arguments, tools and permissions off: Claude gets no built-in tools, no MCP
/// servers and denies anything that would ask; Codex runs read-only (exec never asks for
/// approval); OpenCode's are denied by [`env`]. Flags as `--help` documents them in Claude
/// Code 2.1.350, Codex 0.178.0 and OpenCode 1.19.6.
fn args(cli: &str, model: &str) -> Vec<String> {
    let mut a: Vec<String> = Vec::new();
    let has = !model.is_empty();
    match cli {
        "claude" => {
            a.extend(
                [
                    "-p",
                    "--tools",
                    "",
                    "--strict-mcp-config",
                    "--permission-mode",
                    "dontAsk",
                ]
                .map(String::from),
            );
            if has {
                a.extend(["--model".into(), model.into()]);
            }
        }
        "codex" => {
            a.extend(["exec", "--skip-git-repo-check", "--sandbox", "read-only"].map(String::from));
            if has {
                a.extend(["-m".into(), model.into()]);
            }
            a.push("-".into());
        }
        _ => {
            a.push("run".into());
            if has {
                a.extend(["-m".into(), model.into()]);
            }
        }
    }
    a
}

/// Environment for the CLI: OpenCode reads `OPENCODE_PERMISSION` last, over its config
/// files, and a `*` rule denies every tool.
fn env(cli: &str) -> Vec<(&'static str, &'static str)> {
    match cli {
        "opencode" => vec![("OPENCODE_PERMISSION", r#"{"*":"deny"}"#)],
        _ => Vec::new(),
    }
}

pub async fn run(cli: &str, model: &str, log: &str) -> Result<Value, RpcError> {
    let input = format!("{PROMPT}\n\n{log}");
    let text = run_cli(cli, model, &input).await?;
    Ok(json!({"text": text}))
}

pub async fn run_ask(
    cli: &str,
    model: &str,
    context: &crate::context::ProjectContext,
    query: &str,
) -> Result<Value, RpcError> {
    let body = context.format_for_prompt();
    let input = format!("{ASK_PROMPT}\n\n{body}\n\nQuestion: {query}");
    let text = run_cli(cli, model, &input).await?;
    Ok(json!({"text": text, "sources": context.sources}))
}

async fn run_cli(cli: &str, model: &str, input: &str) -> Result<String, RpcError> {
    let failed = |m: String| RpcError::new(SUMMARY_FAILED, m);
    let dir = tempfile::tempdir().map_err(|e| failed(format!("no scratch folder: {e}")))?;
    let mut parts = vec![cli.to_string()];
    parts.extend(args(cli, model));
    let parts: Vec<&str> = parts.iter().map(String::as_str).collect();
    let argv = crate::start::login_sh("-lc", "exec \"$0\" \"$@\"", &parts)
        .ok_or_else(|| RpcError::new(INVALID_PARAMS, "model: not a model name"))?;
    let mut child = Command::new(&argv[0])
        .args(&argv[1..])
        .envs(env(cli))
        .current_dir(dir.path())
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        // Its own process group, so a timeout ends what the CLI started too.
        .process_group(0)
        .spawn()
        .map_err(|e| failed(format!("cannot start the shell: {e}")))?;
    let mut stdin = child.stdin.take();
    let (stdout, stderr) = (child.stdout.take(), child.stderr.take());
    let work = async {
        let write = async {
            if let Some(mut s) = stdin.take() {
                // A CLI that exits early closes the pipe: not an error here.
                let _ = s.write_all(input.as_bytes()).await;
            }
        };
        // Both drained past their cap: a CLI that writes more must not die of EPIPE.
        let (_, out, err) = tokio::join!(
            write,
            read_capped(stdout, MAX_OUT, true),
            read_capped(stderr, MAX_ERR, true)
        );
        let status = child.wait().await;
        (out, err, status)
    };
    let Ok((out, err, status)) = tokio::time::timeout(TIMEOUT, work).await else {
        // Not reaped yet: its group goes, then dropping `child` reaps it (kill_on_drop).
        kill_group(&child);
        return Err(failed(format!("{cli} took longer than 2 minutes")));
    };
    let status = status.map_err(|e| failed(format!("{cli}: {e}")))?;
    let stderr = String::from_utf8_lossy(&err).trim().to_string();
    if status.code() == Some(127) || stderr.contains("command not found") {
        return Err(RpcError::new(
            INVALID_PARAMS,
            format!("{cli} isn't installed on this machine"),
        ));
    }
    if !status.success() {
        let why: String = stderr.chars().take(300).collect();
        let why = if why.is_empty() {
            format!("{cli} exited with {status}")
        } else {
            why
        };
        return Err(failed(why));
    }
    Ok(String::from_utf8_lossy(&out).trim().to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_log_says_what_ran_how_it_ended_and_that_it_was_stopped() {
        use agents::ToolKind;
        let tool = |title: &str, status| ChatEvent::Tool {
            id: title.into(),
            name: "Bash".into(),
            kind: ToolKind::Bash,
            title: title.into(),
            status,
            summary: None,
            diff: None,
            output_tail: None,
            truncated: false,
        };
        let events = [
            ChatEvent::Message {
                id: "u".into(),
                role: Role::User,
                text: "Run sleep 60".into(),
            },
            tool("ls", ToolStatus::Ok),
            tool("sleep 60", ToolStatus::Error),
            tool("cargo build", ToolStatus::Running),
            ChatEvent::Notice {
                id: "n".into(),
                text: "Stopped".into(),
                detail: None,
                markdown: false,
            },
            ChatEvent::Thinking {
                id: "t".into(),
                text: "private".into(),
            },
        ];
        assert_eq!(
            log_text(&events),
            "User: Run sleep 60\n\n\
             Tool: ls (done)\n\n\
             Tool: sleep 60 (failed or stopped)\n\n\
             Tool: cargo build (still running)\n\n\
             Event: Stopped\n\n"
        );
    }

    #[test]
    fn every_cli_starts_with_its_tools_off() {
        assert_eq!(
            args("claude", "haiku"),
            [
                "-p",
                "--tools",
                "",
                "--strict-mcp-config",
                "--permission-mode",
                "dontAsk",
                "--model",
                "haiku"
            ]
        );
        assert_eq!(
            args("codex", ""),
            [
                "exec",
                "--skip-git-repo-check",
                "--sandbox",
                "read-only",
                "-"
            ]
        );
        assert_eq!(args("opencode", "a/b"), ["run", "-m", "a/b"]);
        assert_eq!(
            env("opencode"),
            [("OPENCODE_PERMISSION", r#"{"*":"deny"}"#)]
        );
        assert!(env("claude").is_empty() && env("codex").is_empty());
    }
}
