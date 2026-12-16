//! `agent.summarize`: the agent's chat log, summarized by a CLI installed on this machine.
//! Argv only, through the login shell; the log goes on stdin, never into a string run
//! by a shell, and the CLI starts in an empty directory.

use crate::wire_io::*;
use agents::{ChatEvent, Role};
use serde_json::{json, Value};
use std::process::Stdio;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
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

/// The messages of the chat as `User:` / `Agent:` lines, the last `max_chars` characters,
/// plus whether earlier characters were dropped.
pub fn log_text_capped(events: &[ChatEvent], max_chars: usize) -> (String, bool) {
    let text: String = events
        .iter()
        .filter_map(|e| match e {
            ChatEvent::Message { role, text, .. } => {
                let who = if *role == Role::User { "User" } else { "Agent" };
                Some(format!("{who}: {text}\n\n"))
            }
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

fn args(cli: &str, model: &str) -> Vec<String> {
    let mut a: Vec<String> = Vec::new();
    let has = !model.is_empty();
    match cli {
        "claude" => {
            a.push("-p".into());
            if has {
                a.extend(["--model".into(), model.into()]);
            }
        }
        "codex" => {
            a.extend(["exec".into(), "--skip-git-repo-check".into()]);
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

async fn read_capped<R: tokio::io::AsyncRead + Unpin>(r: Option<R>, cap: usize) -> Vec<u8> {
    let mut buf = Vec::new();
    if let Some(r) = r {
        let _ = r.take(cap as u64).read_to_end(&mut buf).await;
    }
    buf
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
    let mut child = Command::new(crate::start::shell())
        .args(["-lc", "exec \"$0\" \"$@\""])
        .arg(cli)
        .args(args(cli, model))
        .current_dir(dir.path())
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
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
        let (_, out, err) = tokio::join!(
            write,
            read_capped(stdout, MAX_OUT),
            read_capped(stderr, MAX_ERR)
        );
        let status = child.wait().await;
        (out, err, status)
    };
    // Dropping `child` on timeout kills it (kill_on_drop).
    let Ok((out, err, status)) = tokio::time::timeout(TIMEOUT, work).await else {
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
