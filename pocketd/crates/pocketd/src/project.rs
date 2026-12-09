//! What the app shows about a project folder: its git branch, how far it is from
//! upstream, and a small logo. Git is run by argv under a short timeout, so a missing,
//! slow or confused `git` leaves those fields null instead of holding anything up.

use crate::fs::{base64, fs_error, resolve};
use crate::wire_io::{RpcError, INVALID_PARAMS};
use serde_json::{json, Value};
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;
use tokio::process::Command;

/// Where a project keeps a picture, best first.
pub const LOGOS: &[&str] = &[
    "favicon.png",
    "favicon.ico",
    "public/favicon.png",
    "public/favicon.ico",
    "static/favicon.png",
    "static/favicon.ico",
    "web/favicon.png",
    "app/web/favicon.png",
    "assets/icon.png",
    "assets/logo.png",
    "icon.png",
    "logo.png",
    ".github/logo.png",
];
/// A logo larger than this is not sent.
pub const MAX_LOGO: u64 = 64 * 1024;
/// One deadline around all the git calls of a request.
const GIT_TIMEOUT: Duration = Duration::from_millis(2500);

pub async fn info(path: &str, home: &Path) -> Result<Value, RpcError> {
    if path.contains('\0') {
        return Err(RpcError::new(
            INVALID_PARAMS,
            "path: must not contain a NUL",
        ));
    }
    // Blocking filesystem work stays off the single runtime thread.
    let (path, home) = (path.to_string(), home.to_path_buf());
    let (root, logo) = tokio::task::spawn_blocking(move || {
        let dir = resolve(&path, &home)?;
        let root = std::fs::canonicalize(&dir).map_err(|e| fs_error(&e, &dir))?;
        let logo = find_logo(&root);
        Ok::<_, RpcError>((root, logo))
    })
    .await
    .map_err(|e| RpcError::new(INVALID_PARAMS, format!("project.info: {e}")))??;
    // One deadline for both git calls, so the answer never waits 2 x the timeout.
    let (branch, behind, ahead) = tokio::time::timeout(GIT_TIMEOUT, git_state(&root))
        .await
        .unwrap_or((None, None, None));
    let (logo_name, logo) = match logo {
        Some((name, bytes)) => (Some(name), Some(base64(&bytes))),
        None => (None, None),
    };
    Ok(json!({"branch": branch, "ahead": ahead, "behind": behind,
        "logo": logo, "logo_name": logo_name}))
}

async fn git_state(root: &Path) -> (Option<String>, Option<u64>, Option<u64>) {
    // A detached checkout prints the literal "HEAD": it has no branch.
    let branch = git(root, &["rev-parse", "--abbrev-ref", "HEAD"])
        .await
        .filter(|b| b != "HEAD");
    let counts = match branch {
        Some(_) => {
            git(
                root,
                &["rev-list", "--left-right", "--count", "@{upstream}...HEAD"],
            )
            .await
        }
        None => None,
    };
    let (behind, ahead) = counts
        .and_then(|c| {
            let mut n = c.split_whitespace().map(|n| n.parse::<u64>().ok());
            Some((n.next()??, n.next()??))
        })
        .unzip();
    (branch, behind, ahead)
}

/// Trimmed stdout of a successful `git -C dir args`, else `None` (also when it is slow).
async fn git(dir: &Path, args: &[&str]) -> Option<String> {
    let run = Command::new("git")
        .arg("-C")
        .arg(dir)
        .args(args)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .output();
    let out = run.await.ok()?;
    if !out.status.success() {
        return None;
    }
    let text = String::from_utf8(out.stdout).ok()?.trim().to_string();
    (!text.is_empty()).then_some(text)
}

/// The first candidate that is a regular file within the cap and really inside `root`.
fn find_logo(root: &Path) -> Option<(String, Vec<u8>)> {
    LOGOS.iter().find_map(|name| {
        let real = std::fs::canonicalize(root.join(name)).ok()?;
        if !real.starts_with(root) {
            return None;
        }
        let meta = std::fs::metadata(&real).ok()?;
        if !meta.is_file() || meta.len() > MAX_LOGO {
            return None;
        }
        Some((name.to_string(), std::fs::read(&real).ok()?))
    })
}
