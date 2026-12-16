//! `project.context`: a bounded, read-only snapshot of a project folder for an AI model
//! (tree, git state, top-level docs, and keyword-matched code snippets). Never runs a
//! shell; git is run by argv under a short timeout and all file reads use `std::fs`.

use crate::fs::{fs_error, resolve};
use crate::wire_io::{RpcError, INVALID_PARAMS};
use serde_json::{json, Value};
use std::collections::{HashSet, VecDeque};
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;
use tokio::process::Command;

pub const DEFAULT_MAX_BYTES: usize = 16_000;
pub const MIN_MAX_BYTES: usize = 4_000;
pub const MAX_MAX_BYTES: usize = 32_000;
const MAX_QUERY_CHARS: usize = 500;
const MAX_TREE_DEPTH: usize = 3;
const MAX_TREE_ENTRIES: usize = 120;
const MAX_DOCS_BYTES: usize = 2_500;
const MAX_SCAN_FILES: usize = 2_000;
const MAX_FILE_BYTES: u64 = 512 * 1024;
const MAX_SNIPPETS: usize = 8;
const SNIPPET_RADIUS: usize = 8;
const GIT_TIMEOUT: Duration = Duration::from_millis(2500);

const SKIP_DIRS: &[&str] = &[
    ".git",
    "node_modules",
    "target",
    "build",
    ".dart_tool",
    ".venv",
    "venv",
    "__pycache__",
    "dist",
    ".next",
    ".gradle",
    ".idea",
    "Pods",
];

const DOC_CANDIDATES: &[&str] = &["README.md", "AGENTS.md", "CLAUDE.md"];

const STOP_WORDS: &[&str] = &[
    "the", "and", "for", "that", "this", "with", "from", "what", "where", "when", "how", "does",
    "are", "was", "were", "have", "has", "had", "not", "but", "you", "your", "our", "can", "could",
    "would", "should", "about", "into", "project", "repo", "code", "file", "files",
];

#[derive(Debug, Clone)]
pub struct ProjectContext {
    pub root: String,
    pub tree: Vec<String>,
    pub git: Option<GitSnapshot>,
    pub docs: Vec<DocEntry>,
    pub snippets: Vec<Snippet>,
    pub sources: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct GitSnapshot {
    pub branch: Option<String>,
    pub status: String,
    pub commits: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct DocEntry {
    pub path: String,
    pub text: String,
}

#[derive(Debug, Clone)]
pub struct Snippet {
    pub path: String,
    pub line: usize,
    pub text: String,
}

impl ProjectContext {
    pub fn to_json(&self) -> Value {
        json!({
            "root": self.root,
            "tree": self.tree,
            "git": self.git.as_ref().map(|g| json!({
                "branch": g.branch,
                "status": g.status,
                "commits": g.commits,
            })),
            "docs": self.docs.iter().map(|d| json!({
                "path": d.path,
                "text": d.text,
            })).collect::<Vec<_>>(),
            "snippets": self.snippets.iter().map(|s| json!({
                "path": s.path,
                "line": s.line,
                "text": s.text,
            })).collect::<Vec<_>>(),
            "sources": self.sources,
        })
    }

    /// Compact plain-text representation suitable for a model prompt.
    pub fn format_for_prompt(&self) -> String {
        let mut out = String::new();
        out.push_str(&format!("Project root: {}\n", self.root));
        if let Some(g) = &self.git {
            if let Some(b) = &g.branch {
                out.push_str(&format!("Git branch: {b}\n"));
            }
            if !g.status.is_empty() {
                out.push_str("Git status:\n");
                out.push_str(&g.status);
                out.push('\n');
            }
            if !g.commits.is_empty() {
                out.push_str("Recent commits:\n");
                for c in &g.commits {
                    out.push_str(&format!("  {c}\n"));
                }
            }
        }
        if !self.tree.is_empty() {
            out.push_str("\nFiles:\n");
            for p in &self.tree {
                out.push_str(&format!("  {p}\n"));
            }
        }
        for d in &self.docs {
            out.push_str(&format!("\n--- {} ---\n{}\n", d.path, d.text));
        }
        for s in &self.snippets {
            out.push_str(&format!("\n--- {}:{} ---\n{}\n", s.path, s.line, s.text));
        }
        out
    }
}

pub fn check_query(query: &str) -> Result<(), RpcError> {
    if query.contains('\0') {
        return Err(RpcError::new(
            INVALID_PARAMS,
            "query: must not contain a NUL",
        ));
    }
    if query.trim().is_empty() {
        return Err(RpcError::new(INVALID_PARAMS, "query: must not be empty"));
    }
    if query.chars().count() > MAX_QUERY_CHARS {
        return Err(RpcError::new(
            INVALID_PARAMS,
            format!("query: at most {MAX_QUERY_CHARS} characters"),
        ));
    }
    Ok(())
}

pub async fn gather(
    path: &str,
    home: &Path,
    query: &str,
    max_bytes: usize,
) -> Result<ProjectContext, RpcError> {
    if path.contains('\0') {
        return Err(RpcError::new(
            INVALID_PARAMS,
            "path: must not contain a NUL",
        ));
    }
    check_query(query)?;
    let budget = max_bytes.clamp(MIN_MAX_BYTES, MAX_MAX_BYTES);
    let (path_owned, home_owned, query_owned) =
        (path.to_string(), home.to_path_buf(), query.to_string());

    let (root, tree, docs, snippets) = tokio::task::spawn_blocking(move || {
        let dir = resolve(&path_owned, &home_owned)?;
        let root = fs::canonicalize(&dir).map_err(|e| fs_error(&e, &dir))?;
        if !root.is_dir() {
            return Err(RpcError::new(
                crate::fs::FS_ERROR,
                format!("{} is not a folder", root.display()),
            ));
        }
        let tree = walk_tree(&root);
        let docs = read_docs(&root, MAX_DOCS_BYTES.min(budget / 3));
        let used: usize = tree.iter().map(|s| s.len() + 3).sum::<usize>()
            + docs
                .iter()
                .map(|d| d.text.len() + d.path.len() + 16)
                .sum::<usize>();
        let remaining = budget.saturating_sub(used).saturating_sub(1_200);
        let terms = extract_terms(&query_owned);
        let snippets = if terms.is_empty() || remaining < 200 {
            Vec::new()
        } else {
            find_snippets(&root, &terms, remaining)
        };
        Ok::<_, RpcError>((root, tree, docs, snippets))
    })
    .await
    .map_err(|e| RpcError::new(INVALID_PARAMS, format!("project.context: {e}")))??;

    let git = git_snapshot(&root).await;
    let mut sources = Vec::new();
    if git.is_some() {
        sources.push("git status & log".to_string());
    }
    for d in &docs {
        sources.push(d.path.clone());
    }
    for s in &snippets {
        sources.push(format!("{}:{}", s.path, s.line));
    }
    Ok(ProjectContext {
        root: root.to_string_lossy().into_owned(),
        tree,
        git,
        docs,
        snippets,
        sources,
    })
}

/// Source files whose names may say "token" or "password" without holding one.
const CODE_EXTS: [&str; 24] = [
    "rs", "dart", "py", "ts", "tsx", "js", "jsx", "mjs", "cjs", "go", "java", "kt", "kts", "swift",
    "c", "h", "cc", "cpp", "hpp", "cs", "rb", "php", "scala", "lua",
];

/// Hidden files and folders (`.env`, `.ssh`, `.aws`), keys, state and config files that
/// hold credentials, and names with a secret word as a whole word (`tokens.json`,
/// `secret_key.txt`; not `tokenizer.rs`, and not source files at all for that rule).
fn secret_like(name: &str) -> bool {
    let n = name.to_lowercase();
    if n.starts_with('.')
        || ["id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "env."]
            .iter()
            .any(|k| n.starts_with(k))
        || n == "env"
        || [
            ".pem",
            ".key",
            ".p12",
            ".pfx",
            ".jks",
            ".keystore",
            ".kdbx",
            ".ovpn",
            ".tfvars",
            ".tfstate",
            ".env",
        ]
        .iter()
        .any(|e| n.ends_with(e))
        || [
            ".env.",
            "kubeconfig",
            "service-account",
            "service_account",
            "adminsdk",
            "apikey",
            "api_key",
            "api-key",
            "htpasswd",
            "credential",
        ]
        .iter()
        .any(|w| n.contains(w))
    {
        return true;
    }
    let ext = n.rsplit_once('.').map(|(_, e)| e).unwrap_or("");
    if CODE_EXTS.contains(&ext) {
        return false;
    }
    // Words of the original name, so `apiToken.json` splits too.
    let mut words: Vec<String> = Vec::new();
    let mut cur = String::new();
    let mut prev_lower = false;
    for c in name.chars() {
        if (!c.is_alphanumeric() || (c.is_uppercase() && prev_lower)) && !cur.is_empty() {
            words.push(std::mem::take(&mut cur).to_lowercase());
        }
        if c.is_alphanumeric() {
            cur.push(c);
        }
        prev_lower = c.is_lowercase();
    }
    if !cur.is_empty() {
        words.push(cur.to_lowercase());
    }
    words.iter().any(|w| {
        matches!(
            w.as_str(),
            "secret" | "secrets" | "password" | "passwords" | "passwd" | "token" | "tokens"
        )
    })
}

/// A run of at least `min` characters of `ok` right after `prefix` anywhere in `line`.
fn prefixed_run(line: &str, prefix: &str, min: usize, ok: impl Fn(char) -> bool) -> bool {
    line.match_indices(prefix).any(|(i, _)| {
        line[i + prefix.len()..]
            .chars()
            .take_while(|c| ok(*c))
            .count()
            >= min
    })
}

/// A line that carries a private key header or a well-known key shape.
fn line_has_secret(line: &str) -> bool {
    (line.contains("-----BEGIN") && line.contains("PRIVATE KEY"))
        || prefixed_run(line, "sk-", 16, |c| {
            c.is_ascii_alphanumeric() || c == '_' || c == '-'
        })
        || prefixed_run(line, "AKIA", 16, |c| {
            c.is_ascii_digit() || c.is_ascii_uppercase()
        })
        || prefixed_run(line, "ghp_", 20, |c| c.is_ascii_alphanumeric() || c == '_')
        || line.contains("xoxb-")
        || line.contains("xoxp-")
}

fn should_skip_dir(name: &str) -> bool {
    SKIP_DIRS.contains(&name)
}

fn walk_tree(root: &Path) -> Vec<String> {
    let mut out = Vec::new();
    let mut queue: VecDeque<(PathBuf, usize)> = VecDeque::new();
    queue.push_back((root.to_path_buf(), 0));
    while let Some((dir, depth)) = queue.pop_front() {
        if depth >= MAX_TREE_DEPTH || out.len() >= MAX_TREE_ENTRIES {
            break;
        }
        let Ok(read) = fs::read_dir(&dir) else {
            continue;
        };
        let mut entries: Vec<_> = read.flatten().collect();
        entries.sort_by_key(|e| e.file_name().to_string_lossy().to_lowercase());
        for entry in entries {
            if out.len() >= MAX_TREE_ENTRIES {
                break;
            }
            let name = entry.file_name().to_string_lossy().into_owned();
            let Ok(ft) = entry.file_type() else {
                continue;
            };
            if ft.is_symlink() {
                continue;
            }
            // The tree goes to the model too: secret file names stay out of it.
            if secret_like(&name) {
                continue;
            }
            if ft.is_dir() {
                if should_skip_dir(&name) {
                    continue;
                }
                let rel = entry
                    .path()
                    .strip_prefix(root)
                    .map(|p| format!("{}/", p.to_string_lossy()))
                    .unwrap_or_else(|_| format!("{name}/"));
                out.push(rel);
                if depth + 1 < MAX_TREE_DEPTH {
                    queue.push_back((entry.path(), depth + 1));
                }
            } else if ft.is_file() {
                let rel = entry
                    .path()
                    .strip_prefix(root)
                    .map(|p| p.to_string_lossy().into_owned())
                    .unwrap_or(name);
                out.push(rel);
            }
        }
    }
    out
}

fn read_docs(root: &Path, cap: usize) -> Vec<DocEntry> {
    let mut docs = Vec::new();
    let mut used = 0usize;
    for name in DOC_CANDIDATES {
        if used >= cap {
            break;
        }
        let path = root.join(name);
        let Ok(meta) = fs::metadata(&path) else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        let Ok(f) = fs::File::open(&path) else {
            continue;
        };
        let take = (cap - used) as u64;
        let mut buf = Vec::new();
        if f.take(take).read_to_end(&mut buf).is_err() {
            continue;
        }
        if buf.iter().take(4096).any(|&b| b == 0) {
            continue;
        }
        let text = String::from_utf8_lossy(&buf).into_owned();
        used += text.len();
        docs.push(DocEntry {
            path: (*name).to_string(),
            text,
        });
    }
    docs
}

fn extract_terms(query: &str) -> Vec<String> {
    let mut seen = HashSet::new();
    let mut terms = Vec::new();
    for raw in query.split(|c: char| !c.is_alphanumeric() && c != '_') {
        let t = raw.to_ascii_lowercase();
        if t.len() < 3 || STOP_WORDS.contains(&t.as_str()) {
            continue;
        }
        if seen.insert(t.clone()) {
            terms.push(t);
            if terms.len() >= 8 {
                break;
            }
        }
    }
    terms
}

fn find_snippets(root: &Path, terms: &[String], budget: usize) -> Vec<Snippet> {
    let mut candidates: Vec<(usize, String, usize, String)> = Vec::new();
    let mut stack = vec![root.to_path_buf()];
    let mut scanned = 0usize;

    while let Some(dir) = stack.pop() {
        if scanned >= MAX_SCAN_FILES {
            break;
        }
        let Ok(read) = fs::read_dir(&dir) else {
            continue;
        };
        for entry in read.flatten() {
            if scanned >= MAX_SCAN_FILES {
                break;
            }
            let Ok(ft) = entry.file_type() else {
                continue;
            };
            if ft.is_symlink() {
                continue;
            }
            let name = entry.file_name().to_string_lossy().into_owned();
            // Snippets can go to an external endpoint: never what looks like a secret.
            if secret_like(&name) {
                continue;
            }
            if ft.is_dir() {
                if !should_skip_dir(&name) {
                    stack.push(entry.path());
                }
                continue;
            }
            if !ft.is_file() {
                continue;
            }
            scanned += 1;
            let path = entry.path();
            let Ok(meta) = fs::metadata(&path) else {
                continue;
            };
            if meta.len() == 0 || meta.len() > MAX_FILE_BYTES {
                continue;
            }
            let Ok(bytes) = fs::read(&path) else {
                continue;
            };
            if bytes.iter().take(4096).any(|&b| b == 0) {
                continue;
            }
            let Ok(text) = String::from_utf8(bytes) else {
                continue;
            };
            let lower = text.to_ascii_lowercase();
            let hits = terms.iter().filter(|t| lower.contains(t.as_str())).count();
            if hits == 0 {
                continue;
            }
            let lines: Vec<&str> = text.lines().collect();
            let best_idx = lines
                .iter()
                .enumerate()
                .max_by_key(|(_, l)| {
                    let ll = l.to_ascii_lowercase();
                    terms.iter().filter(|t| ll.contains(t.as_str())).count()
                })
                .map(|(i, _)| i)
                .unwrap_or(0);
            let start = best_idx.saturating_sub(SNIPPET_RADIUS);
            let end = (best_idx + SNIPPET_RADIUS + 1).min(lines.len());
            let body = lines[start..end]
                .iter()
                .map(|l| {
                    if line_has_secret(l) {
                        "[line hidden]"
                    } else {
                        l
                    }
                })
                .collect::<Vec<_>>()
                .join("\n");
            let rel = path
                .strip_prefix(root)
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or(name);
            candidates.push((hits, rel, start + 1, body));
        }
    }

    candidates.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
    let mut out = Vec::new();
    let mut used = 0usize;
    for (_, path, line, text) in candidates.into_iter().take(MAX_SNIPPETS) {
        let cost = path.len() + text.len() + 24;
        if used + cost > budget && !out.is_empty() {
            break;
        }
        let clipped = if text.len() > budget.saturating_sub(used) {
            let take = budget.saturating_sub(used).min(text.len());
            let mut end = take;
            while end > 0 && !text.is_char_boundary(end) {
                end -= 1;
            }
            text[..end].to_string()
        } else {
            text
        };
        used += path.len() + clipped.len() + 24;
        out.push(Snippet {
            path,
            line,
            text: clipped,
        });
    }
    out
}

async fn git_snapshot(root: &Path) -> Option<GitSnapshot> {
    let work = async {
        let branch = git_out(root, &["rev-parse", "--abbrev-ref", "HEAD"]).await?;
        let status_raw = git_out(root, &["status", "--short"])
            .await
            .unwrap_or_default();
        let status = status_raw.lines().take(40).collect::<Vec<_>>().join("\n");
        let commits_raw = git_out(root, &["log", "-n", "5", "--oneline"])
            .await
            .unwrap_or_default();
        let commits = commits_raw
            .lines()
            .filter(|l| !l.trim().is_empty())
            .map(str::to_string)
            .collect();
        Some(GitSnapshot {
            branch: Some(branch.trim().to_string()).filter(|s| !s.is_empty()),
            status,
            commits,
        })
    };
    tokio::time::timeout(GIT_TIMEOUT, work).await.ok().flatten()
}

async fn git_out(root: &Path, args: &[&str]) -> Option<String> {
    let out = Command::new("git")
        .arg("-C")
        .arg(root)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .output()
        .await
        .ok()?;
    if !out.status.success() {
        return None;
    }
    String::from_utf8(out.stdout).ok()
}
