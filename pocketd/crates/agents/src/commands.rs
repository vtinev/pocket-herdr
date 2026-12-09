//! The commands and skills an agent's own `/` menu offers, read from the same places the
//! agent reads them, so the phone suggests what the terminal would.

use crate::AgentKind;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Command {
    /// Without the trigger: `compact`, `caveman`, `ecc:plan`, `prompts:review`.
    pub name: String,
    pub description: String,
    /// `/`, or `$` for a Codex skill.
    pub trigger: String,
    /// `builtin`, `user`, `project`, or the plugin's name.
    pub source: String,
}

/// Built-ins a person runs from the phone; the agent's own list is longer and changes
/// with its version, so these are the ones that are always there.
const CLAUDE_BUILTINS: &[(&str, &str)] = &[
    ("add-dir", "Add a working directory"),
    ("agents", "Manage subagents"),
    ("clear", "Clear the conversation and start fresh"),
    ("compact", "Compact the conversation, with optional focus"),
    ("config", "Open settings"),
    ("context", "Show what fills the context window"),
    ("cost", "Show this session's cost and usage"),
    ("doctor", "Check the installation"),
    ("export", "Export the conversation"),
    ("help", "Show help"),
    ("hooks", "Manage hooks"),
    ("init", "Write a CLAUDE.md for this project"),
    ("login", "Sign in"),
    ("mcp", "Manage MCP servers"),
    ("memory", "Edit memory files"),
    ("model", "Choose the model"),
    ("permissions", "Manage tool permissions"),
    ("plugin", "Manage plugins"),
    ("resume", "Resume an earlier conversation"),
    ("review", "Review a pull request"),
    ("rewind", "Go back to an earlier point"),
    (
        "security-review",
        "Review pending changes for security issues",
    ),
    ("status", "Show version, model and account"),
    ("usage", "Show plan usage limits"),
];

const CODEX_BUILTINS: &[(&str, &str)] = &[
    ("approvals", "Choose what Codex may do without asking"),
    ("compact", "Summarize the conversation to free context"),
    ("diff", "Show the git diff"),
    ("init", "Write an AGENTS.md for this project"),
    ("mcp", "List MCP tools"),
    ("mention", "Mention a file"),
    ("model", "Choose the model and reasoning effort"),
    ("new", "Start a new conversation"),
    ("review", "Review the current changes"),
    ("status", "Show the session configuration and usage"),
];

/// Everything `kind`'s `/` menu would offer for a project at `project`.
pub fn commands_for(kind: AgentKind, home: &Path, project: &Path) -> Vec<Command> {
    match kind {
        AgentKind::Claude => claude(home, project),
        AgentKind::Codex => codex(home, project),
        _ => Vec::new(),
    }
}

fn builtin(list: &[(&str, &str)]) -> Vec<Command> {
    list.iter()
        .map(|(n, d)| Command {
            name: n.to_string(),
            description: d.to_string(),
            trigger: "/".into(),
            source: "builtin".into(),
        })
        .collect()
}

fn claude(home: &Path, project: &Path) -> Vec<Command> {
    let mut out = builtin(CLAUDE_BUILTINS);
    let pdir = project.join(".claude");
    let udir = home.join(".claude");
    // An agent started in the home folder has no project of its own.
    if project != home {
        out.extend(skills(&pdir.join("skills"), "", "/", "project"));
        out.extend(md_commands(&pdir.join("commands"), "", "project"));
    }
    out.extend(skills(&udir.join("skills"), "", "/", "user"));
    out.extend(md_commands(&udir.join("commands"), "", "user"));
    for (plugin, path) in enabled_plugins(home, project) {
        let prefix = format!("{plugin}:");
        out.extend(skills(&path.join("skills"), &prefix, "/", &plugin));
        out.extend(md_commands(&path.join("commands"), &prefix, &plugin));
    }
    dedupe(out)
}

fn codex(home: &Path, project: &Path) -> Vec<Command> {
    let mut out = builtin(CODEX_BUILTINS);
    out.extend(md_commands(
        &home.join(".codex/prompts"),
        "prompts:",
        "user",
    ));
    out.extend(skills(&project.join(".codex/skills"), "", "$", "project"));
    out.extend(skills(&home.join(".codex/skills"), "", "$", "user"));
    dedupe(out)
}

/// The first of each trigger and name wins: project before user, as the agent resolves them.
fn dedupe(list: Vec<Command>) -> Vec<Command> {
    let mut seen = HashSet::new();
    list.into_iter()
        .filter(|c| seen.insert((c.trigger.clone(), c.name.clone())))
        .collect()
}

fn sorted_entries(dir: &Path) -> Vec<PathBuf> {
    let mut v: Vec<PathBuf> = fs::read_dir(dir)
        .map(|r| r.filter_map(|e| e.ok().map(|e| e.path())).collect())
        .unwrap_or_default();
    v.sort();
    v
}

/// `<dir>/<name>/SKILL.md`, unless the skill says it is not for people to invoke.
fn skills(dir: &Path, prefix: &str, trigger: &str, source: &str) -> Vec<Command> {
    sorted_entries(dir)
        .into_iter()
        .filter_map(|d| {
            let text = fs::read_to_string(d.join("SKILL.md")).ok()?;
            let fm = frontmatter(&text);
            if get(&fm, "user-invocable").as_deref() == Some("false") {
                return None;
            }
            let dir_name = d.file_name()?.to_string_lossy().into_owned();
            let name = get(&fm, "name").unwrap_or(dir_name);
            Some(Command {
                name: format!("{prefix}{name}"),
                description: short(&get(&fm, "description").unwrap_or_default()),
                trigger: trigger.into(),
                source: source.into(),
            })
        })
        .collect()
}

/// `<dir>/**/<name>.md`; a subfolder becomes part of the name (`git/push` is `git:push`).
fn md_commands(dir: &Path, prefix: &str, source: &str) -> Vec<Command> {
    let mut out = Vec::new();
    for p in sorted_entries(dir) {
        let Some(stem) = p.file_stem().map(|s| s.to_string_lossy().into_owned()) else {
            continue;
        };
        if p.is_dir() {
            out.extend(md_commands(&p, &format!("{prefix}{stem}:"), source));
        } else if p.extension().is_some_and(|e| e == "md") {
            let Ok(text) = fs::read_to_string(&p) else {
                continue;
            };
            let fm = frontmatter(&text);
            let description = get(&fm, "description").unwrap_or_else(|| {
                body(&text)
                    .lines()
                    .map(str::trim)
                    .find(|l| !l.is_empty())
                    .unwrap_or_default()
                    .trim_start_matches('#')
                    .trim()
                    .to_string()
            });
            out.push(Command {
                name: format!("{prefix}{stem}"),
                description: short(&description),
                trigger: "/".into(),
                source: source.into(),
            });
        }
    }
    out
}

/// Installed plugins that are on for this project: a project-scoped install only in its
/// project, and `enabledPlugins: {"x@y": false}` in any settings layer turns one off.
fn enabled_plugins(home: &Path, project: &Path) -> Vec<(String, PathBuf)> {
    let read = |p: PathBuf| -> Value {
        fs::read_to_string(p)
            .ok()
            .and_then(|t| serde_json::from_str(&t).ok())
            .unwrap_or(Value::Null)
    };
    let installed = read(home.join(".claude/plugins/installed_plugins.json"));
    let mut enabled = serde_json::Map::new();
    for layer in [
        home.join(".claude/settings.json"),
        project.join(".claude/settings.json"),
        project.join(".claude/settings.local.json"),
    ] {
        if let Some(m) = read(layer)["enabledPlugins"].as_object() {
            enabled.extend(m.clone());
        }
    }
    let mut out = Vec::new();
    let Some(plugins) = installed["plugins"].as_object() else {
        return out;
    };
    for (key, installs) in plugins {
        if enabled.get(key).and_then(Value::as_bool) == Some(false) {
            continue;
        }
        let name = key.split('@').next().unwrap_or(key).to_string();
        let here = installs.as_array().into_iter().flatten().find(|i| {
            i["scope"].as_str() != Some("project")
                || i["projectPath"]
                    .as_str()
                    .is_some_and(|p| Path::new(p) == project)
        });
        if let Some(path) = here.and_then(|i| i["installPath"].as_str()) {
            out.push((name, PathBuf::from(path)));
        }
    }
    out.sort();
    out
}

fn short(s: &str) -> String {
    let s = s.trim();
    match s.char_indices().nth(200) {
        Some((i, _)) => format!("{}…", &s[..i]),
        None => s.to_string(),
    }
}

/// The `---` block at the top, as key and value lines (folded values joined).
fn frontmatter(text: &str) -> Vec<(String, String)> {
    let mut lines = text.lines();
    if lines.next().map(str::trim) != Some("---") {
        return Vec::new();
    }
    let mut out: Vec<(String, String)> = Vec::new();
    for line in lines {
        if line.trim() == "---" {
            break;
        }
        if line.starts_with([' ', '\t']) {
            if let Some((_, v)) = out.last_mut() {
                if !v.is_empty() {
                    v.push(' ');
                }
                v.push_str(line.trim());
            }
        } else if let Some((k, v)) = line.split_once(':') {
            let v = v.trim();
            let v = if matches!(v, ">" | "|" | ">-" | "|-") {
                ""
            } else {
                v
            };
            out.push((
                k.trim().to_string(),
                v.trim_matches(['"', '\'']).to_string(),
            ));
        }
    }
    out
}

fn get(fm: &[(String, String)], key: &str) -> Option<String> {
    fm.iter()
        .find(|(k, _)| k == key)
        .map(|(_, v)| v.clone())
        .filter(|v| !v.is_empty())
}

fn body(text: &str) -> &str {
    if !text.starts_with("---") {
        return text;
    }
    text[3..].split_once("\n---").map_or(text, |(_, rest)| rest)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(p: &Path, text: &str) {
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, text).unwrap();
    }

    fn names(list: &[Command]) -> Vec<String> {
        list.iter()
            .filter(|c| c.source != "builtin")
            .map(|c| format!("{}{} ({})", c.trigger, c.name, c.source))
            .collect()
    }

    #[test]
    fn claude_lists_skills_commands_and_enabled_plugins() {
        let home = tempfile::tempdir().unwrap();
        let proj = tempfile::tempdir().unwrap();
        let h = home.path();
        write(
            &h.join(".claude/skills/caveman/SKILL.md"),
            "---\nname: caveman\ndescription: >\n  Terse voice.\n  Stays on.\n---\nbody",
        );
        write(
            &h.join(".claude/skills/hidden/SKILL.md"),
            "---\nname: hidden\nuser-invocable: false\n---\n",
        );
        write(
            &h.join(".claude/commands/git/push.md"),
            "# Push the branch\n",
        );
        write(
            &proj.path().join(".claude/skills/deploy/SKILL.md"),
            "---\ndescription: \"Ship it\"\n---\n",
        );
        let on = h.join("plugins/on");
        let off = h.join("plugins/off");
        let other = h.join("plugins/other");
        write(
            &on.join("skills/plan/SKILL.md"),
            "---\nname: plan\ndescription: Plan\n---\n",
        );
        write(
            &on.join("commands/build.md"),
            "---\ndescription: Build it\n---\n",
        );
        write(&off.join("skills/x/SKILL.md"), "---\nname: x\n---\n");
        write(&other.join("skills/y/SKILL.md"), "---\nname: y\n---\n");
        let installed = serde_json::json!({"version": 2, "plugins": {
            "ecc@m": [{"scope": "user", "installPath": on}],
            "gone@m": [{"scope": "user", "installPath": off}],
            "elsewhere@m": [{"scope": "project", "projectPath": "/somewhere/else", "installPath": other}],
        }});
        write(
            &h.join(".claude/plugins/installed_plugins.json"),
            &installed.to_string(),
        );
        write(
            &h.join(".claude/settings.json"),
            r#"{"enabledPlugins": {"gone@m": false}}"#,
        );

        let list = commands_for(AgentKind::Claude, h, proj.path());
        assert_eq!(
            names(&list),
            vec![
                "/deploy (project)",
                "/caveman (user)",
                "/git:push (user)",
                "/ecc:plan (ecc)",
                "/ecc:build (ecc)",
            ]
        );
        let caveman = list.iter().find(|c| c.name == "caveman").unwrap();
        assert_eq!(caveman.description, "Terse voice. Stays on.");
        assert_eq!(
            list.iter()
                .find(|c| c.name == "git:push")
                .unwrap()
                .description,
            "Push the branch"
        );
        assert!(list
            .iter()
            .any(|c| c.name == "compact" && c.source == "builtin"));
    }

    #[test]
    fn a_project_skill_shadows_a_user_skill_of_the_same_name() {
        let home = tempfile::tempdir().unwrap();
        let proj = tempfile::tempdir().unwrap();
        write(
            &home.path().join(".claude/skills/a/SKILL.md"),
            "---\nname: a\ndescription: user\n---\n",
        );
        write(
            &proj.path().join(".claude/skills/a/SKILL.md"),
            "---\nname: a\ndescription: project\n---\n",
        );
        let list = commands_for(AgentKind::Claude, home.path(), proj.path());
        let a: Vec<_> = list.iter().filter(|c| c.name == "a").collect();
        assert_eq!(a.len(), 1);
        assert_eq!(a[0].description, "project");
    }

    #[test]
    fn codex_skills_use_the_dollar_trigger_and_prompts_the_prompts_prefix() {
        let home = tempfile::tempdir().unwrap();
        let proj = tempfile::tempdir().unwrap();
        write(
            &home.path().join(".codex/skills/review/SKILL.md"),
            "---\nname: review\ndescription: Review\n---\n",
        );
        write(&home.path().join(".codex/prompts/fix.md"), "Fix the bug\n");
        let list = commands_for(AgentKind::Codex, home.path(), proj.path());
        assert_eq!(names(&list), vec!["/prompts:fix (user)", "$review (user)"]);
    }

    #[test]
    fn an_agent_in_the_home_folder_has_user_skills_not_project_ones() {
        let home = tempfile::tempdir().unwrap();
        write(
            &home.path().join(".claude/skills/a/SKILL.md"),
            "---\nname: a\n---\n",
        );
        let list = commands_for(AgentKind::Claude, home.path(), home.path());
        assert_eq!(names(&list), vec!["/a (user)"]);
    }

    #[test]
    fn nothing_on_disk_still_lists_the_builtins() {
        let empty = tempfile::tempdir().unwrap();
        let list = commands_for(AgentKind::Claude, empty.path(), empty.path());
        assert!(list.len() >= 10);
        assert!(commands_for(AgentKind::Omp, empty.path(), empty.path()).is_empty());
    }
}
