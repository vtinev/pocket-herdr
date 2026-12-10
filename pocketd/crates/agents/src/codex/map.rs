use crate::toolcall::{tool_event, ToolCall};
use crate::{ChatEvent, Mapper, PlanItem, PlanStatus, Role, ToolKind, ToolStatus};
use serde_json::Value;
use std::collections::HashMap;

/// The JavaScript double-quoted string literal that follows `marker` in `source`, unescaped.
pub fn js_string_after(source: &str, marker: &str) -> Option<String> {
    let rest = source[source.find(marker)? + marker.len()..]
        .trim_start()
        .strip_prefix('"')?;
    let mut out = String::new();
    let mut chars = rest.chars();
    while let Some(c) = chars.next() {
        match c {
            '"' => return Some(out),
            '\\' => match chars.next()? {
                'n' => out.push('\n'),
                't' => out.push('\t'),
                'r' => out.push('\r'),
                'u' => {
                    let hex: String = chars.by_ref().take(4).collect();
                    out.push(char::from_u32(u32::from_str_radix(&hex, 16).ok()?)?);
                }
                other => out.push(other),
            },
            c => out.push(c),
        }
    }
    None
}

#[derive(Default)]
pub struct CodexMapper {
    calls: HashMap<String, ToolCall>,
    model: Option<String>,
}

impl CodexMapper {
    pub fn new() -> Self {
        Self::default()
    }

    fn message(&self, p: &Value) -> Vec<ChatEvent> {
        let id = p["id"].as_str().unwrap_or_default();
        let parts: Vec<&str> = p["content"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|c| c["text"].as_str())
            .collect();
        match p["role"].as_str() {
            Some("assistant") => {
                let text = parts.join("\n");
                let text = text.trim();
                if text.is_empty() {
                    return Vec::new();
                }
                vec![ChatEvent::Message {
                    id: id.to_string(),
                    role: Role::Agent,
                    text: text.to_string(),
                }]
            }
            Some("user") => {
                let typed: Vec<&str> = parts
                    .iter()
                    .map(|t| strip_hc(t.trim()))
                    .filter(|t| !is_context(t))
                    .collect();
                let text = typed.join("\n");
                let text = text.trim();
                if text.is_empty() {
                    return Vec::new();
                }
                vec![ChatEvent::Message {
                    id: id.to_string(),
                    role: Role::User,
                    text: text.to_string(),
                }]
            }
            _ => Vec::new(),
        }
    }

    fn exec_call(&mut self, p: &Value) -> Vec<ChatEvent> {
        let (Some(id), Some(input)) = (p["call_id"].as_str(), p["input"].as_str()) else {
            return Vec::new();
        };
        let Some(cmd) = js_string_after(input, "cmd:") else {
            return Vec::new();
        };
        let call = if cmd.trim_start().starts_with("apply_patch") {
            let (title, diff) = parse_patch(&cmd);
            ToolCall {
                name: "apply_patch".into(),
                kind: ToolKind::Edit,
                title,
                diff: Some(diff),
            }
        } else {
            ToolCall {
                name: "exec".into(),
                kind: ToolKind::Bash,
                title: cmd,
                diff: None,
            }
        };
        let event = tool_event(id, &call, ToolStatus::Running, None);
        self.calls.insert(id.to_string(), call);
        vec![event]
    }

    fn exec_output(&self, p: &Value) -> Vec<ChatEvent> {
        let Some(id) = p["call_id"].as_str() else {
            return Vec::new();
        };
        let Some(call) = self.calls.get(id) else {
            return Vec::new();
        };
        let texts: Vec<&str> = p["output"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|c| c["text"].as_str())
            .collect();
        // The first part is the harness banner; the result is a JSON document.
        let parsed = texts
            .iter()
            .find_map(|t| serde_json::from_str::<Value>(t).ok());
        let (output, exit) = match &parsed {
            Some(v) => (
                v["output"].as_str().unwrap_or_default().to_string(),
                v["exit_code"].as_i64(),
            ),
            None => (texts.join("\n"), None),
        };
        let failed = exit.is_some_and(|c| c != 0)
            || (call.kind == ToolKind::Edit && !output.contains("Exit code: 0"));
        let status = if failed {
            ToolStatus::Error
        } else {
            ToolStatus::Ok
        };
        vec![tool_event(id, call, status, Some(&output))]
    }

    fn update_plan(&self, p: &Value) -> Vec<ChatEvent> {
        let Some(args) = p["arguments"]
            .as_str()
            .and_then(|a| serde_json::from_str::<Value>(a).ok())
        else {
            return Vec::new();
        };
        let items = args["plan"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|i| PlanItem {
                text: i["step"].as_str().unwrap_or_default().to_string(),
                status: match i["status"].as_str() {
                    Some("in_progress") => PlanStatus::Active,
                    Some("completed") => PlanStatus::Done,
                    _ => PlanStatus::Pending,
                },
            })
            .collect();
        vec![ChatEvent::Plan {
            id: "plan".into(),
            items,
        }]
    }

    fn reasoning(&self, p: &Value) -> Vec<ChatEvent> {
        let text: Vec<&str> = p["summary"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|s| s["text"].as_str())
            .collect();
        let text = text.join("\n");
        if text.trim().is_empty() {
            return Vec::new();
        }
        vec![ChatEvent::Thinking {
            id: p["id"].as_str().unwrap_or_default().to_string(),
            text: text.trim().to_string(),
        }]
    }
}

impl Mapper for CodexMapper {
    fn map_line(&mut self, line: &str) -> Vec<ChatEvent> {
        let Ok(v) = serde_json::from_str::<Value>(line) else {
            return Vec::new();
        };
        let model = match v["type"].as_str() {
            Some("turn_context") => v["payload"]["model"].as_str(),
            Some("world_state") => v["payload"]["state"]["collaboration_mode"]["model"].as_str(),
            _ => None,
        };
        if let Some(m) = model {
            self.model = Some(m.to_string());
        }
        if v["type"].as_str() != Some("response_item") {
            return Vec::new();
        }
        let p = &v["payload"];
        match p["type"].as_str() {
            Some("message") => self.message(p),
            Some("custom_tool_call") if p["name"].as_str() == Some("exec") => self.exec_call(p),
            Some("custom_tool_call_output") => self.exec_output(p),
            Some("function_call") if p["name"].as_str() == Some("update_plan") => {
                self.update_plan(p)
            }
            Some("function_call") if p["name"].as_str() == Some("request_user_input_async") => {
                ask_async(p)
            }
            Some("reasoning") => self.reasoning(p),
            _ => Vec::new(),
        }
    }

    fn model(&self) -> Option<&str> {
        self.model.as_deref()
    }
}

/// Codex 0.175's question: it returns at once and the turn ends, so the person answers
/// with a plain reply. The chat shows what was asked, as the agent's words.
fn ask_async(p: &Value) -> Vec<ChatEvent> {
    let Some(args) = p["arguments"]
        .as_str()
        .and_then(|a| serde_json::from_str::<Value>(a).ok())
    else {
        return Vec::new();
    };
    let text = args["questions"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|q| {
            let options: Vec<String> = q["options"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|o| o.as_str().map(|o| format!("- {o}")))
                .collect();
            let title = q["title"].as_str().unwrap_or_default();
            if options.is_empty() {
                title.to_string()
            } else {
                format!("{title}\n\n{}", options.join("\n"))
            }
        })
        .collect::<Vec<_>>()
        .join("\n\n");
    if text.trim().is_empty() {
        return Vec::new();
    }
    vec![ChatEvent::Message {
        id: p["call_id"].as_str().unwrap_or_default().to_string(),
        role: Role::Agent,
        text,
    }]
}

/// What herdr-core adds around text it delivers is not the person's.
fn strip_hc(s: &str) -> &str {
    match (s.starts_with("<hc "), s.strip_suffix("</hc>")) {
        (true, Some(inner)) => inner.split_once('>').map_or(s, |(_, body)| body),
        _ => s,
    }
}

/// Context Codex injects as user messages: not typed by the person.
fn is_context(s: &str) -> bool {
    s.is_empty()
        || s == "[omitted]"
        || s.starts_with("<environment_context>")
        || s.starts_with("# AGENTS.md")
        || s.starts_with("<user_instructions>")
}

/// The first file an `apply_patch` heredoc touches, and its added/removed lines.
fn parse_patch(cmd: &str) -> (String, String) {
    let mut title = String::new();
    let mut diff = Vec::new();
    for line in cmd.lines() {
        if let Some(rest) = ["*** Add File: ", "*** Update File: ", "*** Delete File: "]
            .iter()
            .find_map(|m| line.strip_prefix(m))
        {
            if title.is_empty() {
                title = rest.to_string();
            }
        } else if !line.starts_with("***") && (line.starts_with('+') || line.starts_with('-')) {
            diff.push(line);
        }
    }
    if title.is_empty() {
        title = "apply_patch".into();
    }
    (title, diff.join("\n"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn map_fixture(case: &str) -> Vec<ChatEvent> {
        let path = format!(
            "{}/../../../fixtures/codex/{case}/session.jsonl",
            env!("CARGO_MANIFEST_DIR")
        );
        let raw = std::fs::read_to_string(&path).unwrap();
        let mut m = CodexMapper::new();
        raw.lines().flat_map(|l| m.map_line(l)).collect()
    }

    fn tools(ev: &[ChatEvent]) -> Vec<&ChatEvent> {
        ev.iter()
            .filter(|e| matches!(e, ChatEvent::Tool { .. }))
            .collect()
    }

    #[test]
    fn codex_plain_turn_skips_environment_context() {
        let ev = map_fixture("plain-turn");
        let messages: Vec<_> = ev
            .iter()
            .filter_map(|e| match e {
                ChatEvent::Message { role, text, .. } => Some((*role, text.clone())),
                _ => None,
            })
            .collect();
        assert_eq!(messages.len(), 2, "{messages:?}");
        assert_eq!(
            messages[0],
            (Role::User, "say hello in one short sentence".to_string())
        );
        assert_eq!(messages[1].0, Role::Agent);
        assert!(!messages[1].1.is_empty());
    }

    #[test]
    fn codex_exec_maps_bash_tool_title() {
        let ev = map_fixture("exec-approval");
        let t = tools(&ev);
        assert_eq!(t.len(), 2, "start and end of one command");
        match (t[0], t[1]) {
            (
                ChatEvent::Tool {
                    kind,
                    title,
                    status: ToolStatus::Running,
                    ..
                },
                ChatEvent::Tool {
                    title: end_title,
                    status,
                    output_tail,
                    ..
                },
            ) => {
                assert_eq!(*kind, ToolKind::Bash);
                assert_eq!(title, "touch marker.txt && ls -la");
                assert_eq!(end_title, title);
                assert_eq!(*status, ToolStatus::Ok);
                assert!(output_tail.as_deref().unwrap().contains("marker.txt"));
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn codex_apply_patch_maps_edit_diff() {
        let ev = map_fixture("apply-patch");
        let patch = tools(&ev)
            .into_iter()
            .find_map(|e| match e {
                ChatEvent::Tool {
                    kind: ToolKind::Edit,
                    title,
                    diff,
                    ..
                } => Some((title.clone(), diff.clone())),
                _ => None,
            })
            .expect("an edit tool");
        assert_eq!(patch.0, "hello.txt");
        assert_eq!(patch.1.as_deref(), Some("+hi"));
    }

    #[test]
    fn codex_nonzero_exit_is_error_status() {
        let ev = map_fixture("apply-patch");
        let failed = tools(&ev)
            .into_iter()
            .any(|e| matches!(e, ChatEvent::Tool { title, status: ToolStatus::Error, .. } if title == "ls -ld hello.txt"));
        assert!(failed, "the failed ls must be an error");
    }

    #[test]
    fn js_string_unescapes_quotes_newlines_and_backslashes() {
        let src =
            r#"text(await tools.exec_command({cmd:"echo \"a\\b\"\nnext\ttab",workdir:"/w"}))"#;
        assert_eq!(
            js_string_after(src, "cmd:").as_deref(),
            Some("echo \"a\\b\"\nnext\ttab")
        );
        assert_eq!(js_string_after(src, "workdir:").as_deref(), Some("/w"));
        assert_eq!(js_string_after(src, "missing:"), None);
        assert_eq!(js_string_after("cmd:\"unterminated", "cmd:"), None);
    }

    #[test]
    fn an_async_question_shows_its_title_and_options() {
        // Captured from Codex 0.175: the question returns at once and the turn ends, so the
        // person answers with a plain reply; the chat has to show what was asked.
        let line = r#"{"timestamp":"2026-12-10T17:26:23.215Z","type":"response_item","payload":{"type":"function_call","status":"completed","id":"fc_0786","name":"request_user_input_async","arguments":"{\"questions\":[{\"title\":\"Which color do you choose?\",\"options\":[\"Red\",\"Green\",\"Blue\"]}]}","call_id":"call_29ac"}}"#;
        let ev = CodexMapper::new().map_line(line);
        match &ev[..] {
            [ChatEvent::Message { role, text, .. }] => {
                assert_eq!(*role, Role::Agent);
                assert_eq!(text, "Which color do you choose?\n\n- Red\n- Green\n- Blue");
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn codex_update_plan_maps_plan_items() {
        let mut m = CodexMapper::new();
        let line = serde_json::json!({"type": "response_item", "payload": {"type": "function_call", "name": "update_plan", "call_id": "c1",
            "arguments": "{\"plan\":[{\"step\":\"Fix\",\"status\":\"in_progress\"},{\"step\":\"Ship\",\"status\":\"pending\"},{\"step\":\"Done\",\"status\":\"completed\"}]}"}});
        let ev = m.map_line(&line.to_string());
        match &ev[0] {
            ChatEvent::Plan { items, .. } => {
                let got: Vec<_> = items.iter().map(|i| (i.text.as_str(), i.status)).collect();
                assert_eq!(
                    got,
                    [
                        ("Fix", PlanStatus::Active),
                        ("Ship", PlanStatus::Pending),
                        ("Done", PlanStatus::Done)
                    ]
                );
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn codex_reasoning_summary_maps_to_thinking_and_empty_is_skipped() {
        let mut m = CodexMapper::new();
        let with = serde_json::json!({"type": "response_item", "payload": {"type": "reasoning", "id": "r1", "summary": [{"type": "summary_text", "text": "Checking files"}]}});
        assert!(
            matches!(&m.map_line(&with.to_string())[..], [ChatEvent::Thinking { text, .. }] if text == "Checking files")
        );
        let empty = serde_json::json!({"type": "response_item", "payload": {"type": "reasoning", "id": "r2", "summary": []}});
        assert!(m.map_line(&empty.to_string()).is_empty());
    }

    #[test]
    fn codex_garbage_yields_nothing() {
        let mut m = CodexMapper::new();
        for bad in [
            "",
            "nope",
            "{}",
            "{\"type\":\"response_item\"}",
            "{\"type\":\"response_item\",\"payload\":5}",
        ] {
            assert!(m.map_line(bad).is_empty(), "{bad:?}");
        }
    }

    #[test]
    fn codex_model_comes_from_turn_context_or_world_state() {
        let mut m = CodexMapper::new();
        assert_eq!(m.model(), None);
        m.map_line(r#"{"type":"turn_context","payload":{"model":"gpt-5-codex"}}"#);
        assert_eq!(m.model(), Some("gpt-5-codex"));
        m.map_line(r#"{"type":"world_state","payload":{"state":{"collaboration_mode":{"model":"gpt-5.6-sol"}}}}"#);
        assert_eq!(m.model(), Some("gpt-5.6-sol"));
    }
}
