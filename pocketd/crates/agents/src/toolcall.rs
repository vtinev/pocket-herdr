use crate::{tail_bytes, ChatEvent, ToolKind, ToolStatus, TOOL_OUTPUT_TAIL};

/// What a tool result needs from the call it answers: the replacing event repeats it all.
pub(crate) struct ToolCall {
    pub(crate) name: String,
    pub(crate) kind: ToolKind,
    pub(crate) title: String,
    pub(crate) diff: Option<String>,
}

pub(crate) fn tool_event(
    id: &str,
    call: &ToolCall,
    status: ToolStatus,
    result: Option<&str>,
) -> ChatEvent {
    let (summary, output_tail, truncated) = match result {
        Some(text) if !text.is_empty() => {
            let (tail, cut) = tail_bytes(text, TOOL_OUTPUT_TAIL);
            let first = text
                .lines()
                .map(str::trim)
                .find(|l| !l.is_empty())
                .map(|l| l.chars().take(160).collect());
            (first, Some(tail), cut)
        }
        _ => (None, None, false),
    };
    // A diff shows its start: a 1 MB Write would otherwise go to the phone whole.
    let (diff, diff_cut) = match &call.diff {
        Some(d) if d.len() > TOOL_OUTPUT_TAIL => {
            let mut end = TOOL_OUTPUT_TAIL;
            while !d.is_char_boundary(end) {
                end -= 1;
            }
            (Some(d[..end].to_string()), true)
        }
        d => (d.clone(), false),
    };
    // The phone shows a diff in place of the output: only its own cut counts then.
    let truncated = if diff.is_some() { diff_cut } else { truncated };
    ChatEvent::Tool {
        id: id.to_string(),
        name: call.name.clone(),
        kind: call.kind,
        title: call.title.clone(),
        status,
        summary,
        diff,
        output_tail,
        truncated,
    }
}
