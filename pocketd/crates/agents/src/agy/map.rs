use crate::toolcall::{tool_event, ToolCall};
use crate::{ChatEvent, Mapper, PlanItem, PlanStatus, Role, ToolKind, ToolStatus};
use serde_json::Value;
use std::collections::VecDeque;

/// Antigravity's transcript is one JSON record per step. A tool call sits in the
/// `PLANNER_RESPONSE` that makes it and carries no id; its result is a later `GENERIC`
/// step, in call order, before the next planner or user step. So calls wait in a queue
/// that a new planner or user step empties.
#[derive(Default)]
pub struct AgyMapper {
    /// `None` for a call with nothing to show a result for (the plan).
    waiting: VecDeque<Option<(String, ToolCall)>>,
    model: Option<String>,
}

impl AgyMapper {
    pub fn new() -> Self {
        Self::default()
    }

    fn user(&mut self, v: &Value, step: u64) -> Vec<ChatEvent> {
        let raw = v["content"].as_str().unwrap_or_default();
        let inner = raw
            .split_once("<USER_REQUEST>")
            .and_then(|(_, rest)| rest.split_once("</USER_REQUEST>"))
            .map_or(raw, |(typed, _)| typed);
        let text = strip_hc(inner.trim()).trim();
        if text.is_empty() {
            return Vec::new();
        }
        vec![ChatEvent::Message {
            id: format!("s{step}"),
            role: Role::User,
            text: text.to_string(),
        }]
    }

    fn planner(&mut self, v: &Value, step: u64) -> Vec<ChatEvent> {
        if let Some(m) = v["model"].as_str() {
            self.model = Some(m.to_string());
        }
        let mut out = Vec::new();
        if let Some(t) = v["thinking"]
            .as_str()
            .map(str::trim)
            .filter(|t| !t.is_empty())
        {
            out.push(ChatEvent::Thinking {
                id: format!("s{step}-thinking"),
                text: t.to_string(),
            });
        }
        if let Some(t) = v["content"]
            .as_str()
            .map(str::trim)
            .filter(|t| !t.is_empty())
        {
            out.push(ChatEvent::Message {
                id: format!("s{step}"),
                role: Role::Agent,
                text: t.to_string(),
            });
        }
        for (i, c) in v["tool_calls"].as_array().into_iter().flatten().enumerate() {
            let name = c["name"].as_str().unwrap_or_default();
            let args = &c["args"];
            if name == "update_steps" {
                out.push(plan(args));
                self.waiting.push_back(None);
                continue;
            }
            let id = format!("s{step}-{i}");
            let call = tool_call(name, args);
            out.push(tool_event(&id, &call, ToolStatus::Running, None));
            if name == "invoke_subagent" {
                out.push(ChatEvent::Subagent {
                    id: format!("{id}-agent"),
                    parent_tool_id: id.clone(),
                    title: call.title.clone(),
                    model: arg(args, "Model"),
                });
            }
            self.waiting.push_back(Some((id, call)));
        }
        out
    }

    fn result(&mut self, v: &Value) -> Vec<ChatEvent> {
        let Some(Some((id, call))) = self.waiting.pop_front() else {
            return Vec::new();
        };
        let body = strip_header(v["content"].as_str().unwrap_or_default()).replace("\r\n", "\n");
        let (mut output, mut exit) = (body.as_str(), None);
        if call.kind == ToolKind::Bash {
            if let Some((banner, rest)) = body.split_once("Command output:\n") {
                output = rest;
                exit = banner
                    .trim()
                    .strip_prefix("Command exited with code ")
                    .and_then(|n| n.trim_end_matches('.').parse::<i64>().ok());
            }
        }
        let status = match v["status"].as_str() {
            Some("ERROR") => ToolStatus::Error,
            Some("RUNNING") => ToolStatus::Running,
            _ if exit.is_some_and(|c| c != 0) => ToolStatus::Error,
            _ => ToolStatus::Ok,
        };
        let failure;
        if status == ToolStatus::Error && output.trim().is_empty() {
            failure = v["error"].as_str().unwrap_or_default().to_string();
            output = &failure;
        }
        vec![tool_event(&id, &call, status, Some(output.trim_end()))]
    }
}

impl Mapper for AgyMapper {
    fn map_line(&mut self, line: &str) -> Vec<ChatEvent> {
        let Ok(v) = serde_json::from_str::<Value>(line) else {
            return Vec::new();
        };
        let step = v["step_index"].as_u64().unwrap_or_default();
        match v["type"].as_str() {
            Some("USER_INPUT") => {
                self.waiting.clear();
                self.user(&v, step)
            }
            Some("PLANNER_RESPONSE") => {
                self.waiting.clear();
                self.planner(&v, step)
            }
            Some("GENERIC") => self.result(&v),
            Some("CHECKPOINT") => vec![ChatEvent::Notice {
                id: format!("s{step}"),
                text: "Conversation compacted".into(),
                detail: None,
                markdown: false,
            }],
            Some("ERROR_MESSAGE") => vec![ChatEvent::Notice {
                id: format!("s{step}"),
                text: "The model returned an error".into(),
                detail: v["error"].as_str().map(String::from),
                markdown: false,
            }],
            _ => Vec::new(),
        }
    }

    fn model(&self) -> Option<&str> {
        self.model.as_deref()
    }
}

/// A tool argument: agy writes each value as a JSON document inside the JSON string.
fn arg(args: &Value, key: &str) -> Option<String> {
    let raw = args[key].as_str()?;
    match serde_json::from_str::<Value>(raw) {
        Ok(Value::String(s)) => Some(s),
        _ => Some(raw.to_string()),
    }
}

fn tool_call(name: &str, args: &Value) -> ToolCall {
    let (kind, title, diff) = match name {
        "read_file" => (ToolKind::Read, arg(args, "Path"), None),
        "write_file" => (
            ToolKind::Edit,
            arg(args, "Path"),
            arg(args, "Content").map(|c| diff_of("", &c)),
        ),
        "edit_file" => (ToolKind::Edit, arg(args, "Path"), edit_diff(args)),
        "run_command" => (ToolKind::Bash, arg(args, "CommandLine"), None),
        "search_web" => (ToolKind::Web, arg(args, "query"), None),
        "invoke_subagent" => (
            ToolKind::Task,
            arg(args, "Role").or_else(|| arg(args, "TypeName")),
            None,
        ),
        _ => (ToolKind::Other, None, None),
    };
    ToolCall {
        name: name.to_string(),
        kind,
        title: title
            .filter(|t| !t.is_empty())
            .unwrap_or_else(|| name.to_string()),
        diff,
    }
}

/// Removed lines then added lines, one `-`/`+` prefix each.
fn diff_of(removed: &str, added: &str) -> String {
    let lines = |s: &'static str, text: &str| -> Vec<String> {
        if text.is_empty() {
            return Vec::new();
        }
        text.trim_end_matches('\n')
            .split('\n')
            .map(|l| format!("{s}{l}"))
            .collect()
    };
    let mut all = lines("-", removed);
    all.extend(lines("+", added));
    all.join("\n")
}

/// `edit_file` carries one Target/Replacement pair, or a JSON list of them as `Edits`.
fn edit_diff(args: &Value) -> Option<String> {
    if let (Some(t), Some(r)) = (arg(args, "Target"), arg(args, "Replacement")) {
        return Some(diff_of(&t, &r));
    }
    let edits: Vec<Value> = serde_json::from_str(args["Edits"].as_str()?).ok()?;
    let parts: Vec<String> = edits
        .iter()
        .map(|e| {
            diff_of(
                e["Target"].as_str().unwrap_or_default(),
                e["Replacement"].as_str().unwrap_or_default(),
            )
        })
        .collect();
    Some(parts.join("\n"))
}

fn plan(args: &Value) -> ChatEvent {
    let steps: Vec<Value> = args["steps"]
        .as_str()
        .and_then(|s| serde_json::from_str(s).ok())
        .unwrap_or_default();
    ChatEvent::Plan {
        // One plan per conversation: each `update_steps` is the whole list again.
        id: "plan".into(),
        items: steps
            .iter()
            .filter_map(|s| {
                Some(PlanItem {
                    text: s["title"].as_str()?.to_string(),
                    status: match s["status"].as_str() {
                        Some("in_progress") => PlanStatus::Active,
                        // A skipped step is settled; it must not stay pending forever.
                        Some("done") | Some("skipped") => PlanStatus::Done,
                        _ => PlanStatus::Pending,
                    },
                })
            })
            .collect(),
    }
}

/// What herdr-core adds around text it delivers is not the person's.
fn strip_hc(s: &str) -> &str {
    match (s.starts_with("<hc "), s.strip_suffix("</hc>")) {
        (true, Some(inner)) => inner.split_once('>').map_or(s, |(_, body)| body),
        _ => s,
    }
}

/// Every result starts with its two timestamp lines.
fn strip_header(s: &str) -> &str {
    let mut rest = s;
    while let Some((line, tail)) = rest.split_once('\n') {
        if line.starts_with("Created At:") || line.starts_with("Completed At:") {
            rest = tail;
        } else {
            break;
        }
    }
    if rest.starts_with("Created At:") || rest.starts_with("Completed At:") {
        ""
    } else {
        rest
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{PlanStatus, Role, ToolKind, ToolStatus, TOOL_OUTPUT_TAIL};
    use serde_json::json;

    fn map_lines(lines: &[String]) -> (Vec<ChatEvent>, AgyMapper) {
        let mut m = AgyMapper::new();
        let ev = lines.iter().flat_map(|l| m.map_line(l)).collect();
        (ev, m)
    }

    fn map_fixture(case: &str) -> (Vec<ChatEvent>, AgyMapper) {
        let path = format!(
            "{}/../../../fixtures/agy/{case}/transcript.jsonl",
            env!("CARGO_MANIFEST_DIR")
        );
        let raw = std::fs::read_to_string(&path).unwrap();
        let lines: Vec<String> = raw.lines().map(String::from).collect();
        map_lines(&lines)
    }

    fn tool<'a>(ev: &'a [ChatEvent], id: &str) -> &'a ChatEvent {
        ev.iter()
            .rev()
            .find(|e| matches!(e, ChatEvent::Tool { id: i, .. } if i == id))
            .unwrap_or_else(|| panic!("no tool {id} in {ev:?}"))
    }

    #[test]
    fn agy_messages_are_the_typed_text_and_the_reply() {
        let (ev, _) = map_fixture("tools-and-plan");
        let messages: Vec<_> = ev
            .iter()
            .filter_map(|e| match e {
                ChatEvent::Message { role, text, .. } => Some((*role, text.as_str())),
                _ => None,
            })
            .collect();
        assert_eq!(messages.len(), 7, "{messages:?}");
        // The request wrapper, the metadata and the hc envelope are not the person's words.
        assert_eq!(
            messages[0],
            (
                Role::User,
                "Read notes.txt, then run ls -la and tell me how many files there are."
            )
        );
        assert_eq!(messages[1].0, Role::Agent);
        assert!(messages[1].1.contains("1 file"), "{messages:?}");
        assert!(messages.iter().all(|(_, t)| !t.contains("USER_REQUEST")));
    }

    #[test]
    fn agy_thinking_comes_before_what_it_led_to() {
        let (ev, _) = map_fixture("tools-and-plan");
        let first = ev
            .iter()
            .position(|e| matches!(e, ChatEvent::Thinking { .. }))
            .unwrap();
        let ChatEvent::Thinking { text, .. } = &ev[first] else {
            unreachable!()
        };
        assert!(!text.is_empty() && text == text.trim());
        assert!(matches!(&ev[first + 1], ChatEvent::Tool { name, .. } if name == "read_file"));
    }

    #[test]
    fn agy_read_file_is_a_read_tool_with_the_file_as_title() {
        let (ev, _) = map_fixture("tools-and-plan");
        let ChatEvent::Tool {
            kind,
            title,
            status,
            output_tail,
            ..
        } = tool(&ev, "s1-0")
        else {
            unreachable!()
        };
        assert_eq!(*kind, ToolKind::Read);
        assert_eq!(title, "/w/agy/notes.txt");
        assert_eq!(*status, ToolStatus::Ok);
        let out = output_tail.as_deref().unwrap();
        assert!(out.contains("alpha"), "{out}");
        assert!(!out.contains("Created At"), "{out}");
    }

    #[test]
    fn agy_run_command_is_bash_and_its_output_is_without_the_exit_banner() {
        let (ev, _) = map_fixture("tools-and-plan");
        let ChatEvent::Tool {
            kind,
            title,
            status,
            output_tail,
            ..
        } = tool(&ev, "s3-0")
        else {
            unreachable!()
        };
        assert_eq!(*kind, ToolKind::Bash);
        assert_eq!(title, "ls -la");
        assert_eq!(*status, ToolStatus::Ok);
        let out = output_tail.as_deref().unwrap();
        assert!(out.contains("notes.txt"), "{out}");
        assert!(!out.contains("Command exited"), "{out}");
        assert!(!out.contains('\r'), "{out:?}");
    }

    #[test]
    fn agy_write_and_edit_are_edit_tools_with_a_diff() {
        let (ev, _) = map_fixture("tools-and-plan");
        let ChatEvent::Tool {
            kind, title, diff, ..
        } = tool(&ev, "s7-1")
        else {
            unreachable!()
        };
        assert_eq!(*kind, ToolKind::Edit);
        assert_eq!(title, "/w/agy/hello.txt");
        assert_eq!(diff.as_deref(), Some("+hi"));
        let ChatEvent::Tool { kind, diff, .. } = tool(&ev, "s10-1") else {
            unreachable!()
        };
        assert_eq!(*kind, ToolKind::Edit);
        assert_eq!(diff.as_deref(), Some("-hi\n+hello"));
    }

    #[test]
    fn agy_update_steps_is_the_plan_and_later_ones_replace_it() {
        let (ev, _) = map_fixture("tools-and-plan");
        let plans: Vec<_> = ev
            .iter()
            .filter_map(|e| match e {
                ChatEvent::Plan { id, items } => Some((id.clone(), items.clone())),
                _ => None,
            })
            .collect();
        assert_eq!(plans.len(), 5, "{plans:?}");
        assert!(plans.iter().all(|(id, _)| *id == plans[0].0));
        let first: Vec<_> = plans[0]
            .1
            .iter()
            .map(|i| (i.text.as_str(), i.status))
            .collect();
        assert_eq!(
            first,
            vec![
                ("Create hello.txt with hi", PlanStatus::Active),
                ("Edit hello.txt to hello", PlanStatus::Pending)
            ]
        );
        assert!(plans[2].1.iter().all(|i| i.status == PlanStatus::Done));
        // The plan is not also a tool row.
        assert!(!ev
            .iter()
            .any(|e| matches!(e, ChatEvent::Tool { name, .. } if name == "update_steps")));
    }

    #[test]
    fn agy_model_comes_from_the_planner_steps() {
        let (_, m) = map_fixture("tools-and-plan");
        assert_eq!(m.model(), Some("gemini-4-neon-medium"));
        assert_eq!(AgyMapper::new().model(), None);
    }

    fn planner(step: u32, calls: serde_json::Value) -> String {
        json!({"step_index": step, "source": "MODEL", "type": "PLANNER_RESPONSE",
               "status": "DONE", "tool_calls": calls})
        .to_string()
    }

    fn result(step: u32, status: &str, content: &str) -> String {
        json!({"step_index": step, "source": "MODEL", "type": "GENERIC",
               "status": status, "content": content})
        .to_string()
    }

    #[test]
    fn agy_a_failed_step_is_an_error_tool() {
        let (ev, _) = map_lines(&[
            planner(1, json!([{"name": "read_file", "args": {"Path": "\"/w/x\""}}])),
            json!({"step_index": 2, "source": "MODEL", "type": "GENERIC", "status": "ERROR",
                   "error": "no such file", "content": "Encountered error in step execution: no such file"})
            .to_string(),
        ]);
        let ChatEvent::Tool {
            status,
            output_tail,
            ..
        } = tool(&ev, "s1-0")
        else {
            unreachable!()
        };
        assert_eq!(*status, ToolStatus::Error);
        assert!(output_tail.as_deref().unwrap().contains("no such file"));
    }

    #[test]
    fn agy_a_nonzero_exit_is_an_error_and_a_call_without_a_result_is_running() {
        let (ev, _) = map_lines(&[
            planner(1, json!([{"name": "run_command", "args": {"CommandLine": "\"false\""}}])),
            result(2, "DONE", "Created At: a\nCompleted At: b\nCommand exited with code 1.\n\nCommand output:\nboom\n"),
            planner(3, json!([{"name": "run_command", "args": {"CommandLine": "\"sleep 9\""}}])),
        ]);
        let ChatEvent::Tool { status, .. } = tool(&ev, "s1-0") else {
            unreachable!()
        };
        assert_eq!(*status, ToolStatus::Error);
        let ChatEvent::Tool { status, .. } = tool(&ev, "s3-0") else {
            unreachable!()
        };
        assert_eq!(*status, ToolStatus::Running);
    }

    #[test]
    fn agy_results_pair_with_calls_in_order_and_never_cross_a_new_step() {
        let (ev, _) = map_lines(&[
            planner(
                1,
                json!([
                {"name": "run_command", "args": {"CommandLine": "\"a\""}},
                {"name": "run_command", "args": {"CommandLine": "\"b\""}}]),
            ),
            result(
                2,
                "DONE",
                "Command exited with code 0.\n\nCommand output:\nout-a",
            ),
            // The second result never came; the next step must not take the first's slot.
            planner(
                3,
                json!([{"name": "run_command", "args": {"CommandLine": "\"c\""}}]),
            ),
            result(
                4,
                "DONE",
                "Command exited with code 0.\n\nCommand output:\nout-c",
            ),
        ]);
        let out = |id| match tool(&ev, id) {
            ChatEvent::Tool { output_tail, .. } => output_tail.clone(),
            _ => unreachable!(),
        };
        assert_eq!(out("s1-0").as_deref(), Some("out-a"));
        assert_eq!(out("s1-1"), None);
        assert_eq!(out("s3-0").as_deref(), Some("out-c"));
    }

    #[test]
    fn agy_tool_kinds() {
        let call = |name: &str| {
            let (ev, _) = map_lines(&[planner(1, json!([{"name": name, "args": {}}]))]);
            match tool(&ev, "s1-0") {
                ChatEvent::Tool { kind, .. } => *kind,
                _ => unreachable!(),
            }
        };
        assert_eq!(call("search_web"), ToolKind::Web);
        assert_eq!(call("invoke_subagent"), ToolKind::Task);
        assert_eq!(call("manage_task"), ToolKind::Other);
        assert_eq!(call("something_new"), ToolKind::Other);
    }

    #[test]
    fn agy_a_subagent_is_named_under_its_tool() {
        let (ev, _) = map_lines(&[planner(
            4,
            json!([{"name": "invoke_subagent",
                    "args": {"Role": "\"reviewer\"", "Model": "\"gemini-x\"", "Prompt": "\"look\""}}]),
        )]);
        assert!(ev.iter().any(|e| matches!(e, ChatEvent::Subagent { parent_tool_id, title, model, .. }
            if parent_tool_id == "s4-0" && title == "reviewer" && model.as_deref() == Some("gemini-x"))));
    }

    #[test]
    fn agy_long_tool_output_is_cut_to_its_tail() {
        let big = "x".repeat(TOOL_OUTPUT_TAIL * 3);
        let (ev, _) = map_lines(&[
            planner(
                1,
                json!([{"name": "run_command", "args": {"CommandLine": "\"cat\""}}]),
            ),
            result(
                2,
                "DONE",
                &format!("Command exited with code 0.\n\nCommand output:\n{big}"),
            ),
        ]);
        let ChatEvent::Tool {
            output_tail,
            truncated,
            ..
        } = tool(&ev, "s1-0")
        else {
            unreachable!()
        };
        assert!(*truncated);
        assert_eq!(output_tail.as_deref().unwrap().len(), TOOL_OUTPUT_TAIL);
    }

    #[test]
    fn agy_system_steps_are_notices_or_nothing() {
        let (ev, _) = map_lines(&[
            json!({"step_index": 1, "source": "SYSTEM", "type": "SYSTEM_MESSAGE", "status": "DONE", "content": "x"}).to_string(),
            json!({"step_index": 2, "source": "SYSTEM", "type": "CHECKPOINT", "status": "DONE", "content": "# Resuming"}).to_string(),
            json!({"step_index": 3, "source": "SYSTEM", "type": "ERROR_MESSAGE", "status": "DONE", "error": "model output error", "content": "Error: model output error"}).to_string(),
        ]);
        assert_eq!(ev.len(), 2, "{ev:?}");
        assert!(matches!(&ev[0], ChatEvent::Notice { text, .. } if text.contains("compact")));
        assert!(
            matches!(&ev[1], ChatEvent::Notice { detail: Some(d), .. } if d.contains("model output error"))
        );
    }

    #[test]
    fn agy_garbage_yields_nothing() {
        let (ev, _) = map_lines(&[
            "".into(),
            "not json".into(),
            "[]".into(),
            "{\"type\":5}".into(),
        ]);
        assert!(ev.is_empty());
    }
}
