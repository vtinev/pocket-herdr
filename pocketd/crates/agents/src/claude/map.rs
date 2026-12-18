use crate::toolcall::{tool_event, ToolCall};
use crate::{ChatEvent, Mapper, PlanItem, PlanStatus, Role, ToolKind, ToolStatus};
use serde_json::Value;
use std::collections::HashMap;

#[derive(Default)]
pub struct ClaudeMapper {
    calls: HashMap<String, ToolCall>,
    model: Option<String>,
    /// The last command the person ran, to title its output.
    command: Option<String>,
    /// A subagent's own log: every record in it is marked as a sidechain, and all of them are its thread.
    own_thread: bool,
}

impl ClaudeMapper {
    pub fn new() -> Self {
        Self::default()
    }

    /// For a subagent's log, whose records are all `isSidechain`.
    pub fn for_subagent() -> Self {
        Self {
            own_thread: true,
            ..Self::default()
        }
    }

    fn user(&mut self, v: &Value) -> Vec<ChatEvent> {
        if v["isMeta"].as_bool() == Some(true) || v["turnCompanion"].as_bool() == Some(true) {
            return Vec::new();
        }
        let id = v["uuid"].as_str().unwrap_or_default();
        // Claude writes "[Request interrupted by user…]" as a user record of its own
        // when the person stops a turn: a notice, never their message.
        if v["interruptedMessageId"].is_string() {
            return vec![ChatEvent::Notice {
                id: id.to_string(),
                text: "Stopped".to_string(),
                detail: None,
                markdown: false,
            }];
        }
        if v["isCompactSummary"].as_bool() == Some(true) {
            return vec![ChatEvent::Notice {
                id: id.to_string(),
                text: "Context compacted".to_string(),
                detail: None,
                markdown: false,
            }];
        }
        match &v["message"]["content"] {
            Value::String(text) => {
                if let Some(out) = tag(text, "local-command-stdout") {
                    let out = out.trim();
                    if out.is_empty() {
                        return Vec::new();
                    }
                    return vec![ChatEvent::Notice {
                        id: id.to_string(),
                        text: self.command.clone().unwrap_or_else(|| "Output".to_string()),
                        detail: Some(out.to_string()),
                        markdown: false,
                    }];
                }
                if let Some(name) = tag(text, "command-name") {
                    let name = name.trim().to_string();
                    let args = tag(text, "command-args").unwrap_or_default().trim();
                    self.command = Some(name.clone());
                    let typed = if args.is_empty() {
                        name
                    } else {
                        format!("{name} {args}")
                    };
                    return user_message(id, &typed).into_iter().collect();
                }
                user_message(id, text).into_iter().collect()
            }
            Value::Array(blocks) => {
                let mut out = Vec::new();
                let mut typed = Vec::new();
                for b in blocks {
                    match b["type"].as_str() {
                        Some("tool_result") => out.extend(self.tool_result(b, &v["toolUseResult"])),
                        Some("text") => typed.push(b["text"].as_str().unwrap_or_default()),
                        _ => {}
                    }
                }
                out.extend(user_message(id, &typed.join("\n")));
                out
            }
            _ => Vec::new(),
        }
    }

    fn assistant(&mut self, v: &Value) -> Vec<ChatEvent> {
        let Some(blocks) = v["message"]["content"].as_array() else {
            return Vec::new();
        };
        let id = v["uuid"]
            .as_str()
            .or_else(|| v["message"]["id"].as_str())
            .unwrap_or_default();
        let mut out = Vec::new();
        for (i, b) in blocks.iter().enumerate() {
            match b["type"].as_str() {
                Some("text") => {
                    let text = b["text"].as_str().unwrap_or_default().trim();
                    if !text.is_empty() {
                        out.push(ChatEvent::Message {
                            id: format!("{id}:{i}"),
                            role: Role::Agent,
                            text: text.to_string(),
                        });
                    }
                }
                Some("thinking") => {
                    let text = b["thinking"].as_str().unwrap_or_default().trim();
                    if !text.is_empty() {
                        out.push(ChatEvent::Thinking {
                            id: format!("{id}:{i}"),
                            text: text.to_string(),
                        });
                    }
                }
                Some("tool_use") => out.extend(self.tool_use(b)),
                _ => {}
            }
        }
        out
    }

    fn tool_use(&mut self, b: &Value) -> Vec<ChatEvent> {
        let (Some(id), Some(name)) = (b["id"].as_str(), b["name"].as_str()) else {
            return Vec::new();
        };
        let input = &b["input"];
        if name == "TodoWrite" {
            return vec![ChatEvent::Plan {
                id: "todos".into(),
                items: plan_items(input),
            }];
        }
        let kind = tool_kind(name);
        let call = ToolCall {
            name: name.to_string(),
            kind,
            title: tool_title(name, input),
            diff: tool_diff(name, input),
        };
        let mut out = vec![tool_event(id, &call, ToolStatus::Running, None)];
        if kind == ToolKind::Task {
            out.push(ChatEvent::Subagent {
                id: id.to_string(),
                parent_tool_id: id.to_string(),
                title: call.title.clone(),
                model: input["model"].as_str().map(str::to_string),
            });
        }
        self.calls.insert(id.to_string(), call);
        out
    }

    /// `record` is the structured result Claude keeps beside the text (`toolUseResult`).
    fn tool_result(&mut self, b: &Value, record: &Value) -> Vec<ChatEvent> {
        let Some(id) = b["tool_use_id"].as_str() else {
            return Vec::new();
        };
        // Answered: forgotten, or a long session keeps every call it ever made.
        let Some(call) = self.calls.remove(id) else {
            return Vec::new();
        };
        let text = match &b["content"] {
            Value::String(s) => s.clone(),
            Value::Array(parts) => parts
                .iter()
                .filter_map(|p| p["text"].as_str())
                .collect::<Vec<_>>()
                .join("\n"),
            _ => String::new(),
        };
        let status = if b["is_error"].as_bool() == Some(true) {
            ToolStatus::Error
        } else {
            ToolStatus::Ok
        };
        // An answered question shows what was picked, not only that the tool ran.
        if let Some(title) = (call.name == "AskUserQuestion")
            .then(|| answers_title(record))
            .flatten()
        {
            let call = ToolCall {
                name: call.name.clone(),
                kind: call.kind,
                title,
                diff: None,
            };
            return vec![tool_event(id, &call, status, Some(&text))];
        }
        vec![tool_event(id, &call, status, Some(&text))]
    }
}

impl Mapper for ClaudeMapper {
    fn map_line(&mut self, line: &str) -> Vec<ChatEvent> {
        let Ok(v) = serde_json::from_str::<Value>(line) else {
            return Vec::new();
        };
        // A subagent's own turns live in its own log; they are not this conversation.
        if !self.own_thread && v["isSidechain"].as_bool() == Some(true) {
            return Vec::new();
        }
        match v["type"].as_str() {
            Some("user") => self.user(&v),
            Some("assistant") => {
                // `<synthetic>` marks harness notices, not a model that answered.
                if let Some(m) = v["message"]["model"]
                    .as_str()
                    .filter(|m| *m != "<synthetic>")
                {
                    self.model = Some(m.to_string());
                }
                self.assistant(&v)
            }
            // A message sent while Claude works, taken inside the running turn: the log has
            // no user line for it, only this record. Another agent's message comes the same
            // way: a subagent's report, or another session's message.
            Some("attachment") if v["attachment"]["type"] == "queued_command" => {
                let id = v["uuid"].as_str().unwrap_or_default();
                let a = &v["attachment"];
                if a["origin"]["kind"] == "peer" {
                    return peer_message(id, &a["origin"]).into_iter().collect();
                }
                let text = match &a["prompt"] {
                    Value::String(s) => s.clone(),
                    // Text with pictures: the text blocks.
                    Value::Array(blocks) => blocks
                        .iter()
                        .filter_map(|b| b["text"].as_str())
                        .collect::<Vec<_>>()
                        .join("\n"),
                    _ => String::new(),
                };
                user_message(id, &text).into_iter().collect()
            }
            _ => Vec::new(),
        }
    }

    fn model(&self) -> Option<&str> {
        self.model.as_deref()
    }
}

/// What the person typed. The `<hc from="t7">…</hc>` wrapper herdr-core adds to text it
/// delivers is not theirs, and harness notices that arrive as user records are not typed.
fn user_message(id: &str, raw: &str) -> Option<ChatEvent> {
    let text = crate::unwrap_pasted(strip_hc(raw.trim()));
    if text.is_empty()
        || text.starts_with("<system-reminder>")
        || text.starts_with("<task-notification")
    {
        return None;
    }
    Some(ChatEvent::Message {
        id: id.to_string(),
        role: Role::User,
        text: text.to_string(),
    })
}

/// A subagent's report or another session's message: a notice under who sent it, its
/// text as markdown. Never the person's own message.
fn peer_message(id: &str, origin: &Value) -> Option<ChatEvent> {
    let handback = origin["handback"] == true;
    let report = origin[if handback {
        "handbackReportText"
    } else {
        "body"
    }]
    .as_str()?
    .trim();
    if report.is_empty() {
        return None;
    }
    let name = origin["name"].as_str().filter(|n| !n.is_empty());
    let text = match (handback, name) {
        (true, _) => "Subagent report".to_string(),
        (false, Some(n)) => format!("Message from {n}"),
        (false, None) => "Message from another agent".to_string(),
    };
    Some(ChatEvent::Notice {
        id: id.to_string(),
        text,
        detail: Some(report.to_string()),
        markdown: true,
    })
}

/// The text inside the first `<name>…</name>` in `s`.
fn tag<'a>(s: &'a str, name: &str) -> Option<&'a str> {
    let open = format!("<{name}>");
    let close = format!("</{name}>");
    let start = s.find(&open)? + open.len();
    let end = s[start..].find(&close)? + start;
    Some(&s[start..end])
}

fn strip_hc(s: &str) -> &str {
    match (s.starts_with("<hc "), s.strip_suffix("</hc>")) {
        (true, Some(inner)) => inner.split_once('>').map_or(s, |(_, body)| body),
        _ => s,
    }
}

fn tool_kind(name: &str) -> ToolKind {
    match name {
        "Read" => ToolKind::Read,
        "Edit" | "MultiEdit" | "Write" | "NotebookEdit" => ToolKind::Edit,
        "Bash" => ToolKind::Bash,
        "Grep" | "Glob" => ToolKind::Search,
        "WebFetch" | "WebSearch" => ToolKind::Web,
        "Task" | "Agent" => ToolKind::Task,
        _ => ToolKind::Other,
    }
}

fn tool_title(name: &str, input: &Value) -> String {
    let pick = |keys: &[&str]| {
        keys.iter()
            .find_map(|k| input[*k].as_str())
            .map(str::to_string)
    };
    let title = match name {
        "Bash" => pick(&["command"]),
        "Read" | "Edit" | "MultiEdit" | "Write" => pick(&["file_path"]),
        "NotebookEdit" => pick(&["notebook_path"]),
        "Grep" | "Glob" => pick(&["pattern"]),
        "WebFetch" => pick(&["url"]),
        "WebSearch" => pick(&["query"]),
        "AskUserQuestion" => input["questions"].as_array().map(|qs| {
            qs.iter()
                .filter_map(|q| q["question"].as_str())
                .collect::<Vec<_>>()
                .join(" · ")
        }),
        _ => pick(&["description"]),
    }
    .filter(|t| !t.is_empty());
    title.unwrap_or_else(|| name.to_string())
}

/// "Colour: Blue · Size: M" from an AskUserQuestion result: each question's short header
/// (its text when it has none) and the answer, in the order asked.
fn answers_title(record: &Value) -> Option<String> {
    let answers = record["answers"].as_object()?;
    let parts: Vec<String> = record["questions"]
        .as_array()?
        .iter()
        .filter_map(|q| {
            let text = q["question"].as_str()?;
            let answer = answers.get(text)?.as_str()?;
            let name = q["header"]
                .as_str()
                .filter(|h| !h.is_empty())
                .unwrap_or(text);
            Some(format!("{name}: {answer}"))
        })
        .collect();
    (!parts.is_empty()).then(|| parts.join(" · "))
}

fn tool_diff(name: &str, input: &Value) -> Option<String> {
    let lines = |prefix: char, text: &str| {
        text.lines()
            .map(|l| format!("{prefix}{l}"))
            .collect::<Vec<_>>()
    };
    let mut out = Vec::new();
    match name {
        "Edit" => {
            out.extend(lines('-', input["old_string"].as_str()?));
            out.extend(lines('+', input["new_string"].as_str()?));
        }
        "MultiEdit" => {
            for e in input["edits"].as_array()? {
                out.extend(lines('-', e["old_string"].as_str().unwrap_or_default()));
                out.extend(lines('+', e["new_string"].as_str().unwrap_or_default()));
            }
        }
        "Write" => out.extend(lines('+', input["content"].as_str()?)),
        _ => return None,
    }
    Some(out.join("\n"))
}

fn plan_items(input: &Value) -> Vec<PlanItem> {
    input["todos"]
        .as_array()
        .map(|todos| {
            todos
                .iter()
                .map(|t| PlanItem {
                    text: t["content"].as_str().unwrap_or_default().to_string(),
                    status: match t["status"].as_str() {
                        Some("in_progress") => PlanStatus::Active,
                        Some("completed") => PlanStatus::Done,
                        _ => PlanStatus::Pending,
                    },
                })
                .collect()
        })
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn map_fixture(case: &str) -> Vec<ChatEvent> {
        let path = format!(
            "{}/../../../fixtures/claude/{case}/session.jsonl",
            env!("CARGO_MANIFEST_DIR")
        );
        let raw = std::fs::read_to_string(&path).unwrap();
        let mut m = ClaudeMapper::new();
        raw.lines().flat_map(|l| m.map_line(l)).collect()
    }

    fn last_tool<'a>(events: &'a [ChatEvent], id: &str) -> &'a ChatEvent {
        events
            .iter()
            .rev()
            .find(|e| e.key() == ("tool", id))
            .expect("tool event")
    }

    #[test]
    fn a_long_paste_shows_without_its_wrapper() {
        let line = std::fs::read_to_string(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../../fixtures/claude/sends/user-lines.jsonl"
        ))
        .unwrap()
        .lines()
        .nth(1)
        .unwrap()
        .to_string();
        let events = ClaudeMapper::new().map_line(&line);
        let ChatEvent::Message { text, .. } = &events[0] else {
            panic!("{events:?}")
        };
        assert!(text.starts_with("Reply with just: ok. filler0"), "{text}");
        assert!(!text.contains("pasted_content"), "{text}");
    }

    #[test]
    fn a_message_taken_in_mid_turn_is_the_persons_message() {
        let line = std::fs::read_to_string(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../../fixtures/claude/sends/queued-mid-turn.jsonl"
        ))
        .unwrap();
        let events = ClaudeMapper::new().map_line(line.trim());
        assert_eq!(
            events,
            [ChatEvent::Message {
                id: "4a38290b-add3-4c20-b34b-40d9e5f7ab05".to_string(),
                role: Role::User,
                text: "Then say done".to_string(),
            }]
        );
    }

    fn peer_fixture(name: &str) -> Vec<ChatEvent> {
        let line = std::fs::read_to_string(format!(
            "{}/../../../fixtures/claude/peer/{name}.jsonl",
            env!("CARGO_MANIFEST_DIR")
        ))
        .unwrap();
        ClaudeMapper::new().map_line(line.trim())
    }

    #[test]
    fn a_subagent_report_is_a_notice_not_the_persons_message() {
        let [ChatEvent::Notice {
            text,
            detail: Some(detail),
            markdown: true,
            ..
        }] = &peer_fixture("handback")[..]
        else {
            panic!("{:?}", peer_fixture("handback"));
        };
        assert_eq!(text, "Subagent report");
        assert!(detail.starts_with("Status: DONE."), "{detail}");
        assert!(
            !detail.contains("agent-message"),
            "the frame is not the report"
        );
    }

    #[test]
    fn another_sessions_message_names_its_sender() {
        let [ChatEvent::Notice {
            text,
            detail: Some(detail),
            markdown: true,
            ..
        }] = &peer_fixture("cross-session")[..]
        else {
            panic!("{:?}", peer_fixture("cross-session"));
        };
        assert_eq!(text, "Message from Preview cards visual redesign");
        assert!(detail.starts_with("Preview redesign finished"), "{detail}");
    }

    #[test]
    fn a_stop_is_a_notice_not_the_persons_message() {
        for name in ["tool-use", "turn"] {
            let line = std::fs::read_to_string(format!(
                "{}/../../../fixtures/claude/interrupt/{name}.jsonl",
                env!("CARGO_MANIFEST_DIR")
            ))
            .unwrap();
            let ev = ClaudeMapper::new().map_line(line.trim());
            let [ChatEvent::Notice {
                text,
                detail: None,
                markdown: false,
                ..
            }] = &ev[..]
            else {
                panic!("{name}: {ev:?}");
            };
            assert_eq!(text, "Stopped", "{name}");
        }
    }

    #[test]
    fn plain_turn_maps_user_then_agent_message() {
        let ev = map_fixture("plain-turn");
        let texts: Vec<_> = ev
            .iter()
            .filter_map(|e| match e {
                ChatEvent::Message { role, text, .. } => Some((*role, text.as_str())),
                _ => None,
            })
            .collect();
        assert_eq!(
            texts,
            [
                (Role::User, "say hello in one short sentence"),
                (Role::Agent, "Hello! Ready to help whenever you are.")
            ]
        );
        assert!(
            !ev.iter().any(|e| matches!(e, ChatEvent::Thinking { .. })),
            "empty thinking is not shown"
        );
    }

    #[test]
    fn an_answered_question_says_what_was_picked() {
        let ev = map_fixture("ask-question");
        let titles: Vec<_> = ev
            .iter()
            .filter_map(|e| match e {
                ChatEvent::Tool {
                    name,
                    title,
                    status,
                    ..
                } if name == "AskUserQuestion" => Some((*status, title.as_str())),
                _ => None,
            })
            .collect();
        assert_eq!(
            titles,
            [
                (ToolStatus::Running, "Which pizza toppings do you want?"),
                (ToolStatus::Ok, "Toppings: Cheese, Ham"),
                (
                    ToolStatus::Running,
                    "Which colour do you want? · Which size do you want?"
                ),
                (ToolStatus::Ok, "Colour: Blue · Size: M"),
            ]
        );
    }

    #[test]
    fn bash_permission_maps_running_bash_tool_with_command_title() {
        let ev = map_fixture("bash-permission");
        let tools: Vec<_> = ev
            .iter()
            .filter(|e| matches!(e, ChatEvent::Tool { .. }))
            .collect();
        assert_eq!(tools.len(), 2, "one event when it starts, one when it ends");
        match tools[0] {
            ChatEvent::Tool {
                name,
                kind,
                title,
                status,
                output_tail,
                ..
            } => {
                assert_eq!(
                    (name.as_str(), *kind, title.as_str()),
                    ("Bash", ToolKind::Bash, "touch marker.txt && ls -la")
                );
                assert_eq!(*status, ToolStatus::Running);
                assert!(output_tail.is_none());
            }
            _ => unreachable!(),
        }
        match tools[1] {
            ChatEvent::Tool {
                title,
                status,
                output_tail,
                ..
            } => {
                assert_eq!(
                    title, "touch marker.txt && ls -la",
                    "the result keeps the call's title"
                );
                assert_eq!(*status, ToolStatus::Ok);
                assert!(output_tail.as_deref().unwrap().contains("marker.txt"));
            }
            _ => unreachable!(),
        }
    }

    #[test]
    fn write_maps_edit_tool_with_plus_lines() {
        let ev = map_fixture("edit-and-todo");
        let write = ev
            .iter()
            .find(|e| matches!(e, ChatEvent::Tool { name, .. } if name == "Write"))
            .expect("Write tool");
        match write {
            ChatEvent::Tool {
                kind, title, diff, ..
            } => {
                assert_eq!(*kind, ToolKind::Edit);
                assert_eq!(title, "/work/hello.txt");
                assert_eq!(diff.as_deref(), Some("+hi"));
            }
            _ => unreachable!(),
        }
    }

    fn line(v: serde_json::Value) -> String {
        v.to_string()
    }

    fn assistant(uuid: &str, block: serde_json::Value) -> String {
        line(
            serde_json::json!({"type": "assistant", "uuid": uuid, "message": {"role": "assistant", "id": "msg_1", "content": [block]}}),
        )
    }

    #[test]
    fn edit_maps_diff_with_minus_and_plus_lines() {
        let mut m = ClaudeMapper::new();
        let ev = m.map_line(&assistant(
            "u1",
            serde_json::json!({"type": "tool_use", "id": "tu1", "name": "Edit", "input": {"file_path": "/w/a.rs", "old_string": "let a = 1;\nlet b = 2;", "new_string": "let a = 3;"}}),
        ));
        match &ev[0] {
            ChatEvent::Tool { kind, diff, .. } => {
                assert_eq!(*kind, ToolKind::Edit);
                assert_eq!(
                    diff.as_deref(),
                    Some("-let a = 1;\n-let b = 2;\n+let a = 3;")
                );
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn todowrite_maps_plan_items_with_status() {
        let mut m = ClaudeMapper::new();
        let ev = m.map_line(&assistant(
            "u2",
            serde_json::json!({"type": "tool_use", "id": "tu2", "name": "TodoWrite", "input": {"todos": [
                {"content": "Fix tests", "status": "in_progress", "activeForm": "Fixing tests"},
                {"content": "Ship", "status": "pending", "activeForm": "Shipping"},
                {"content": "Plan", "status": "completed", "activeForm": "Planning"}]}}),
        ));
        let plan = ev.iter().find_map(|e| match e {
            ChatEvent::Plan { items, .. } => Some(items),
            _ => None,
        });
        let items = plan.expect("plan event");
        let got: Vec<_> = items.iter().map(|i| (i.text.as_str(), i.status)).collect();
        assert_eq!(
            got,
            [
                ("Fix tests", PlanStatus::Active),
                ("Ship", PlanStatus::Pending),
                ("Plan", PlanStatus::Done)
            ]
        );
    }

    #[test]
    fn subagent_maps_task_tool_and_subagent_event() {
        let ev = map_fixture("subagent");
        let sub = ev.iter().find_map(|e| match e {
            ChatEvent::Subagent {
                id,
                parent_tool_id,
                title,
                model,
            } => Some((id, parent_tool_id, title, model)),
            _ => None,
        });
        let (id, parent, title, model) = sub.expect("subagent event");
        assert_eq!(id, parent);
        assert_eq!(title, "List folder files");
        assert_eq!(model.as_deref(), Some("haiku"));
        match last_tool(&ev, parent) {
            ChatEvent::Tool { kind, .. } => assert_eq!(*kind, ToolKind::Task),
            _ => unreachable!(),
        }
    }

    #[test]
    fn tool_output_tail_capped_at_4096() {
        let mut m = ClaudeMapper::new();
        m.map_line(&assistant("u3", serde_json::json!({"type": "tool_use", "id": "tu3", "name": "Bash", "input": {"command": "cat big"}})));
        let big = "x".repeat(1_000_000);
        let ev = m.map_line(&line(serde_json::json!({"type": "user", "uuid": "u4", "message": {"role": "user", "content": [
            {"type": "tool_result", "tool_use_id": "tu3", "content": big, "is_error": false}]}})));
        match &ev[0] {
            ChatEvent::Tool {
                output_tail,
                truncated,
                ..
            } => {
                assert!(output_tail.as_ref().unwrap().len() <= 4096);
                assert!(*truncated);
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn a_huge_write_shows_the_start_of_its_diff_marked_cut() {
        let mut m = ClaudeMapper::new();
        let content = format!("first line\n{}", "y".repeat(1_000_000));
        let ev = m.map_line(&assistant("u7", serde_json::json!({"type": "tool_use", "id": "tu7", "name": "Write", "input": {"file_path": "/w/big.txt", "content": content}})));
        match last_tool(&ev, "tu7") {
            ChatEvent::Tool {
                diff, truncated, ..
            } => {
                let diff = diff.as_ref().unwrap();
                assert!(diff.len() <= 4096, "{}", diff.len());
                assert!(diff.starts_with("+first line"));
                assert!(*truncated);
            }
            _ => unreachable!(),
        }
    }

    #[test]
    fn a_long_result_beside_a_whole_diff_does_not_mark_it_cut() {
        // The phone shows the diff, not the output: only the diff's own cut counts.
        let mut m = ClaudeMapper::new();
        m.map_line(&assistant("u5", serde_json::json!({"type": "tool_use", "id": "tu5", "name": "Write", "input": {"file_path": "/w/a.txt", "content": "short"}})));
        let big = "z".repeat(10_000);
        let ev = m.map_line(&line(serde_json::json!({"type": "user", "uuid": "u6", "message": {"role": "user", "content": [
            {"type": "tool_result", "tool_use_id": "tu5", "content": big, "is_error": false}]}})));
        match &ev[0] {
            ChatEvent::Tool {
                diff, truncated, ..
            } => {
                assert!(diff.is_some());
                assert!(!*truncated);
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn an_answered_call_is_forgotten() {
        let mut m = ClaudeMapper::new();
        m.map_line(&assistant("u8", serde_json::json!({"type": "tool_use", "id": "tu8", "name": "Bash", "input": {"command": "ls"}})));
        assert_eq!(m.calls.len(), 1);
        m.map_line(&line(serde_json::json!({"type": "user", "uuid": "u9", "message": {"role": "user", "content": [
            {"type": "tool_result", "tool_use_id": "tu8", "content": "a", "is_error": false}]}})));
        assert!(
            m.calls.is_empty(),
            "a long session would keep every call it ever made"
        );
    }

    #[test]
    fn tool_error_result_is_error_status() {
        let mut m = ClaudeMapper::new();
        m.map_line(&assistant("u5", serde_json::json!({"type": "tool_use", "id": "tu5", "name": "Bash", "input": {"command": "false"}})));
        let ev = m.map_line(&line(serde_json::json!({"type": "user", "uuid": "u6", "message": {"role": "user", "content": [
            {"type": "tool_result", "tool_use_id": "tu5", "content": [{"type": "text", "text": "boom"}], "is_error": true}]}})));
        match &ev[0] {
            ChatEvent::Tool {
                status,
                output_tail,
                ..
            } => {
                assert_eq!(*status, ToolStatus::Error);
                assert_eq!(output_tail.as_deref(), Some("boom"));
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn meta_notification_and_sidechain_records_are_not_messages() {
        let ev = map_fixture("subagent");
        let users: Vec<_> = ev
            .iter()
            .filter_map(|e| match e {
                ChatEvent::Message {
                    role: Role::User,
                    text,
                    ..
                } => Some(text.clone()),
                _ => None,
            })
            .collect();
        assert_eq!(users.len(), 1, "only the typed prompt: {users:?}");
        let mut m = ClaudeMapper::new();
        let side = line(
            serde_json::json!({"type": "user", "uuid": "s1", "isSidechain": true, "message": {"role": "user", "content": "from a subagent"}}),
        );
        assert!(m.map_line(&side).is_empty());
        // In the subagent's own log the same record is its thread.
        let mut own = ClaudeMapper::for_subagent();
        assert_eq!(own.map_line(&side).len(), 1);
    }

    #[test]
    fn garbage_line_yields_nothing() {
        let mut m = ClaudeMapper::new();
        for bad in [
            "",
            "not json",
            "{}",
            "[1,2]",
            "{\"type\":\"unheard-of\"}",
            "{\"type\":\"assistant\",\"message\":7}",
        ] {
            assert!(m.map_line(bad).is_empty(), "{bad:?}");
        }
    }

    #[test]
    fn claude_model_is_the_latest_real_reply() {
        let mut m = ClaudeMapper::new();
        assert_eq!(m.model(), None);
        m.map_line(
            r#"{"type":"assistant","uuid":"a","message":{"model":"claude-opus-5-5","content":[]}}"#,
        );
        assert_eq!(m.model(), Some("claude-opus-5-5"));
        // A subagent's reply and a synthetic notice are not the conversation's model.
        m.map_line(r#"{"type":"assistant","isSidechain":true,"uuid":"b","message":{"model":"claude-haiku-5-5","content":[]}}"#);
        m.map_line(
            r#"{"type":"assistant","uuid":"c","message":{"model":"<synthetic>","content":[]}}"#,
        );
        assert_eq!(m.model(), Some("claude-opus-5-5"));
        m.map_line(r#"{"type":"assistant","uuid":"d","message":{"model":"claude-sonnet-5-5","content":[]}}"#);
        assert_eq!(m.model(), Some("claude-sonnet-5-5"));
    }

    #[test]
    fn claude_compaction_is_a_notice_not_a_message() {
        let mut m = ClaudeMapper::new();
        let ev = m.map_line(r#"{"type":"user","uuid":"c1","isCompactSummary":true,"message":{"role":"user","content":"This session is being continued from a previous conversation that ran out of context."}}"#);
        assert_eq!(
            ev,
            vec![ChatEvent::Notice {
                id: "c1".into(),
                text: "Context compacted".into(),
                detail: None,
                markdown: false,
            }]
        );
    }

    #[test]
    fn claude_command_reads_as_the_person_typed_it() {
        let mut m = ClaudeMapper::new();
        let ev = m.map_line(r#"{"type":"user","uuid":"u1","message":{"role":"user","content":"<command-name>/mcp</command-name>\n            <command-message>mcp</command-message>\n            <command-args>reconnect -all</command-args>"}}"#);
        assert_eq!(
            ev,
            vec![ChatEvent::Message {
                id: "u1".into(),
                role: Role::User,
                text: "/mcp reconnect -all".into()
            }]
        );
        let ev = m.map_line(r#"{"type":"user","uuid":"u2","message":{"role":"user","content":"<command-message>caveman</command-message>\n<command-name>/caveman</command-name>"}}"#);
        assert_eq!(
            ev,
            vec![ChatEvent::Message {
                id: "u2".into(),
                role: Role::User,
                text: "/caveman".into()
            }]
        );
    }

    #[test]
    fn claude_command_output_is_a_notice_under_the_command() {
        let mut m = ClaudeMapper::new();
        m.map_line(r#"{"type":"user","uuid":"u1","message":{"role":"user","content":"<command-name>/mcp</command-name><command-args></command-args>"}}"#);
        let ev = m.map_line(r#"{"type":"user","uuid":"o1","message":{"role":"user","content":"<local-command-stdout>Couldn't reconnect to pane: ENOENT</local-command-stdout>"}}"#);
        assert_eq!(
            ev,
            vec![ChatEvent::Notice {
                id: "o1".into(),
                text: "/mcp".into(),
                detail: Some("Couldn't reconnect to pane: ENOENT".into()),
                markdown: false,
            }]
        );
        // An empty output says nothing.
        assert!(m.map_line(r#"{"type":"user","uuid":"o2","message":{"role":"user","content":"<local-command-stdout></local-command-stdout>"}}"#).is_empty());
    }
}
