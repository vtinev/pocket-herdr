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
    ChatEvent::Tool {
        id: id.to_string(),
        name: call.name.clone(),
        kind: call.kind,
        title: call.title.clone(),
        status,
        summary,
        diff: call.diff.clone(),
        output_tail,
        truncated,
    }
}
