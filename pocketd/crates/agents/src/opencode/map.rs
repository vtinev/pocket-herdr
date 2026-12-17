use crate::toolcall::{tool_event, ToolCall};
use crate::{ChatEvent, Mapper, PlanItem, PlanStatus, Role, ToolKind, ToolStatus};
use serde_json::Value;
use std::collections::HashMap;

/// Maps mirror lines (see the module doc) to chat events. A part's later version has
/// the same id, so it replaces the earlier event: a tool goes running → done in place.
#[derive(Default)]
pub struct OpencodeMapper {
    roles: HashMap<String, Role>,
    model: Option<String>,
}

impl OpencodeMapper {
    pub fn new() -> OpencodeMapper {
        OpencodeMapper::default()
    }

    fn message(&mut self, id: &str, d: &Value) -> Vec<ChatEvent> {
        let user = d["role"] == "user";
        self.roles
            .insert(id.to_string(), if user { Role::User } else { Role::Agent });
        let model = if user {
            d["model"]["modelID"].as_str()
        } else {
            d["modelID"].as_str()
        };
        if let Some(m) = model {
            self.model = Some(m.to_string());
        }
        // A turn that failed (the model unloaded, a provider error) says why.
        let error = &d["error"];
        if error.is_null() {
            return Vec::new();
        }
        let raw = error["data"]["message"].as_str();
        let text = raw
            .and_then(readable_error)
            .or_else(|| raw.map(str::to_string))
            .or_else(|| error["name"].as_str().map(str::to_string))
            .unwrap_or_else(|| "The turn failed".into());
        // The whole provider answer, when the line above is cut out of it.
        let detail = raw.filter(|r| *r != text).map(str::to_string);
        vec![ChatEvent::Notice {
            id: format!("error-{id}"),
            text,
            detail,
            markdown: false,
        }]
    }

    fn part(&self, id: &str, message: &str, role: Option<&str>, d: &Value) -> Vec<ChatEvent> {
        let role = match role {
            Some("user") => Role::User,
            Some(_) => Role::Agent,
            None => self.roles.get(message).copied().unwrap_or(Role::Agent),
        };
        match d["type"].as_str() {
            // Synthetic text is OpenCode's own (a file's content added to a prompt).
            Some("text") if d["synthetic"] != true => {
                let text = d["text"].as_str().unwrap_or_default().trim();
                if text.is_empty() {
                    return Vec::new();
                }
                vec![ChatEvent::Message {
                    id: id.to_string(),
                    role,
                    text: text.to_string(),
                }]
            }
            Some("reasoning") => {
                let text = d["text"].as_str().unwrap_or_default().trim();
                if text.is_empty() {
                    return Vec::new();
                }
                vec![ChatEvent::Thinking {
                    id: id.to_string(),
                    text: text.to_string(),
                }]
            }
            Some("tool") => tool(id, d),
            Some("compaction") => vec![ChatEvent::Notice {
                id: id.to_string(),
                text: "Conversation compacted".into(),
                detail: None,
                markdown: false,
            }],
            _ => Vec::new(),
        }
    }
}

/// The message inside a provider's JSON error, which OpenCode passes on as a string,
/// sometimes after a prefix, sometimes inside another one: `{"message":"…"}` or `… 400: {"error":{"message":"…"}}`.
fn readable_error(raw: &str) -> Option<String> {
    let json: Value = serde_json::from_str(&raw[raw.find('{')?..]).ok()?;
    let m = json["error"]["message"]
        .as_str()
        .or_else(|| json["message"].as_str())?;
    // Providers wrap each other's answers: the innermost message is the reason.
    Some(readable_error(m).unwrap_or_else(|| m.to_string()))
}

fn tool(id: &str, d: &Value) -> Vec<ChatEvent> {
    let name = d["tool"].as_str().unwrap_or("tool");
    let state = &d["state"];
    let input = &state["input"];
    if name == "todowrite" {
        return vec![ChatEvent::Plan {
            id: "todos".into(),
            items: plan_items(input),
        }];
    }
    let kind = match name {
        "read" => ToolKind::Read,
        "edit" | "write" | "patch" | "multiedit" => ToolKind::Edit,
        "bash" => ToolKind::Bash,
        "grep" | "glob" | "list" => ToolKind::Search,
        "webfetch" | "websearch" => ToolKind::Web,
        "task" => ToolKind::Task,
        _ => ToolKind::Other,
    };
    let pick = |k: &str| input[k].as_str().filter(|s| !s.is_empty());
    let title = match name {
        "bash" => pick("command"),
        "read" | "edit" | "write" => pick("filePath"),
        "grep" | "glob" => pick("pattern"),
        "webfetch" => pick("url"),
        "task" => pick("description"),
        "skill" => pick("name"),
        _ => None,
    }
    .or_else(|| state["title"].as_str().filter(|s| !s.is_empty()))
    .unwrap_or(name)
    .to_string();
    let lines = |prefix: char, text: &str| {
        text.lines()
            .map(|l| format!("{prefix}{l}"))
            .collect::<Vec<_>>()
    };
    let diff = match name {
        "edit" => pick("oldString").zip(pick("newString")).map(|(old, new)| {
            let mut out = lines('-', old);
            out.extend(lines('+', new));
            out.join("\n")
        }),
        "write" => pick("content").map(|c| lines('+', c).join("\n")),
        _ => None,
    };
    let call = ToolCall {
        name: name.to_string(),
        kind,
        title,
        diff,
    };
    let (status, result) = match state["status"].as_str() {
        Some("completed") => (ToolStatus::Ok, state["output"].as_str()),
        Some("error") => (ToolStatus::Error, state["error"].as_str()),
        _ => (ToolStatus::Running, None),
    };
    vec![tool_event(id, &call, status, result)]
}

fn plan_items(input: &Value) -> Vec<PlanItem> {
    input["todos"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|t| {
            Some(PlanItem {
                text: t["content"].as_str()?.to_string(),
                status: match t["status"].as_str() {
                    Some("in_progress") => PlanStatus::Active,
                    Some("completed") => PlanStatus::Done,
                    _ => PlanStatus::Pending,
                },
            })
        })
        .collect()
}

impl Mapper for OpencodeMapper {
    fn map_line(&mut self, line: &str) -> Vec<ChatEvent> {
        let Ok(v) = serde_json::from_str::<Value>(line) else {
            return Vec::new();
        };
        let id = v["id"].as_str().unwrap_or_default();
        match v["k"].as_str() {
            Some("m") => self.message(id, &v["data"]),
            Some("p") => self.part(
                id,
                v["m"].as_str().unwrap_or_default(),
                v["role"].as_str(),
                &v["data"],
            ),
            _ => Vec::new(),
        }
    }

    fn model(&self) -> Option<&str> {
        self.model.as_deref()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chat::ChatSource;
    use crate::opencode::db::{fixture, mirror_path};

    fn events(name: &str) -> (Vec<ChatEvent>, Option<String>) {
        let home = tempfile::tempdir().unwrap();
        let (sid, _) = fixture::load(home.path(), name);
        let mut src = ChatSource::new(
            mirror_path(home.path(), &sid),
            Box::new(OpencodeMapper::new()),
        );
        let page = src.window(300).unwrap();
        (page.events, src.model().map(str::to_string))
    }

    #[test]
    fn a_plain_turn_is_the_question_the_thinking_and_the_answer() {
        let (ev, model) = events("plain-turn");
        let shown: Vec<(&str, String)> = ev
            .iter()
            .map(|e| match e {
                ChatEvent::Message {
                    role: Role::User,
                    text,
                    ..
                } => ("user", text.clone()),
                ChatEvent::Message { text, .. } => ("agent", text.clone()),
                ChatEvent::Thinking { text, .. } => ("thinking", text.clone()),
                other => ("other", format!("{other:?}")),
            })
            .collect();
        assert_eq!(shown[0], ("user", "\"Reply with just: ok\"".into()));
        assert_eq!(shown[1].0, "thinking");
        assert_eq!(shown[2], ("agent", "ok".into()));
        assert_eq!(shown.len(), 3);
        assert!(model.is_some());
    }

    #[test]
    fn tools_show_as_cards_with_their_command_diff_and_outcome() {
        let (ev, _) = events("tool-turn");
        let tools: Vec<(&str, ToolKind, ToolStatus, bool)> = ev
            .iter()
            .filter_map(|e| match e {
                ChatEvent::Tool {
                    name,
                    kind,
                    status,
                    diff,
                    ..
                } => Some((name.as_str(), *kind, *status, diff.is_some())),
                _ => None,
            })
            .collect();
        assert!(tools.contains(&("glob", ToolKind::Search, ToolStatus::Ok, false)));
        assert!(tools.contains(&("read", ToolKind::Read, ToolStatus::Ok, false)));
        assert!(tools.contains(&("edit", ToolKind::Edit, ToolStatus::Ok, true)));
        assert!(tools.contains(&("bash", ToolKind::Bash, ToolStatus::Ok, false)));
        let bash = ev.iter().find_map(|e| match e {
            ChatEvent::Tool {
                name,
                title,
                output_tail,
                ..
            } if name == "bash" => Some((title.clone(), output_tail.clone())),
            _ => None,
        });
        let (title, out) = bash.unwrap();
        assert!(title.starts_with("cd /tmp/"), "{title}");
        assert!(out.is_some());
        // Two todo lists, one plan: the later replaces the earlier.
        let plans = ev
            .iter()
            .filter(|e| matches!(e, ChatEvent::Plan { .. }))
            .count();
        assert_eq!(plans, 1);
        assert!(matches!(
            &ev[0],
            ChatEvent::Message {
                role: Role::User,
                ..
            }
        ));
    }

    #[test]
    fn a_failed_turn_says_why() {
        let (ev, _) = events("model-error");
        assert!(
            ev.iter().any(|e| matches!(e,
            ChatEvent::Notice { text, .. } if text.starts_with("request (15386 tokens) exceeds"))),
            "{ev:?}"
        );
        assert!(
            matches!(
                &ev[0],
                ChatEvent::Message {
                    role: Role::User,
                    ..
                }
            ),
            "question first: {ev:?}"
        );
    }

    #[test]
    fn a_tool_finishing_later_replaces_its_running_card() {
        let home = tempfile::tempdir().unwrap();
        let c = crate::opencode::db::tests::db(home.path());
        use crate::opencode::db::tests::{put_message, put_part};
        use serde_json::json;
        put_message(
            &c,
            "s",
            "m1",
            1,
            json!({"role": "assistant", "modelID": "q"}),
        );
        put_part(
            &c,
            "s",
            "m1",
            "p1",
            2,
            json!({"type": "tool", "tool": "bash",
            "state": {"status": "running", "input": {"command": "ls"}}}),
        );
        let mut src = ChatSource::new(
            mirror_path(home.path(), "s"),
            Box::new(OpencodeMapper::new()),
        );
        let first = src.window(300).unwrap();
        assert!(matches!(
            &first.events[0],
            ChatEvent::Tool {
                status: ToolStatus::Running,
                ..
            }
        ));
        put_part(
            &c,
            "s",
            "m1",
            "p1",
            3,
            json!({"type": "tool", "tool": "bash",
            "state": {"status": "completed", "input": {"command": "ls"}, "output": "a.txt\n"}}),
        );
        let (polled, _) = src.poll().unwrap();
        assert!(
            matches!(&polled[0], ChatEvent::Tool { status: ToolStatus::Ok, id, .. } if id == "p1")
        );
        assert_eq!(
            src.window(300).unwrap().events.len(),
            1,
            "replaced, not added"
        );
    }
}
