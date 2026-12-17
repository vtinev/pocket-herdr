//! The phone <-> pocketd wire types (docs/wire.md). Dart mirrors
//! them field for field; `fixtures/wire/*.json` is the shared contract.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// What the phone may do with an agent, by name. An agent without `capabilities` (every
/// herdr-core agent) may do all of them; a name the app does not know grants nothing.
pub const CAPABILITIES: [&str; 9] = [
    "screen",
    "history",
    "keys",
    "send",
    "answer",
    "launch",
    "interrupt",
    "end",
    "model",
];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AgentKind {
    Claude,
    Codex,
    Omp,
    Agy,
    Opencode,
    Pi,
    Gemini,
    /// A plain terminal: the machine's own shell, no agent.
    Shell,
    Other,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Phase {
    NeedsYou,
    Working,
    Idle,
    Done,
    Error,
    Unknown,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Agent {
    /// hc terminal address, e.g. `t2p`.
    pub terminal: String,
    pub kind: AgentKind,
    pub title: String,
    pub cwd: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub project_root: Option<String>,
    /// herdr-app's workspace this terminal sits in, when it has one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub workspace: Option<String>,
    pub phase: Phase,
    pub phase_since_ms: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub activity: Option<String>,
    /// When its log was last written (epoch ms), where pocketd knows the log.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub active_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ask: Option<Ask>,
    pub has_chat: bool,
    /// The agent process this is: `p<pid>-<started_ms>`, or `t<created_ms>` for a shell.
    /// Absent when pocketd cannot tell (no foreground, or no start time).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub run_id: Option<String>,
    /// Where the terminal lives: `"tmux"`; absent for herdr-core.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub backend: Option<String>,
    /// Which pane it is, as tmux's status line names it: `session:window.pane`. Only tmux.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub place: Option<String>,
    /// The names of [`CAPABILITIES`] this agent grants; absent means all of them.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub capabilities: Option<Vec<String>>,
    /// Why a capability is not granted, by name, for the phone to show.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub unavailable_reasons: BTreeMap<String, String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AskKind {
    Permission,
    Question,
    Auth,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Risk {
    Normal,
    High,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Choice {
    pub id: String,
    pub label: String,
    pub primary: bool,
    /// A line under the label: what the option means (an agent's question lists one).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
    /// Why this choice cannot be answered from the phone; the card shows it dimmed with this.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub unavailable: Option<String>,
    /// A multi-select option's box as the screen shows it now.
    #[serde(default, skip_serializing_if = "is_false")]
    pub checked: bool,
}

fn is_false(b: &bool) -> bool {
    !*b
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Ask {
    /// First 16 hex of the sha256 of the normalised prompt text.
    pub id: String,
    pub kind: AskKind,
    pub subject: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub command: Option<String>,
    pub choices: Vec<Choice>,
    pub risk: Risk,
    /// A multi-select question: the person ticks several choices, then submits them all.
    #[serde(default, skip_serializing_if = "is_false")]
    pub multi: bool,
    /// The tab bar of a call with several questions, and the one showing now.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub tabs: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tab: Option<String>,
}

/// A position in an agent's session log.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Cursor {
    pub file: String,
    pub offset: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Role {
    User,
    Agent,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ToolKind {
    Read,
    Edit,
    Bash,
    Search,
    Web,
    Task,
    Other,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ToolStatus {
    Running,
    Ok,
    Error,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PlanStatus {
    Pending,
    Active,
    Done,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PlanItem {
    pub text: String,
    pub status: PlanStatus,
}

/// One thing the chat shows. A later event with the same `type` and `id` replaces the earlier one.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ChatEvent {
    Message {
        id: String,
        role: Role,
        text: String,
    },
    Thinking {
        id: String,
        text: String,
    },
    Tool {
        id: String,
        name: String,
        kind: ToolKind,
        title: String,
        status: ToolStatus,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        summary: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        diff: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        output_tail: Option<String>,
        truncated: bool,
    },
    Plan {
        id: String,
        items: Vec<PlanItem>,
    },
    Subagent {
        id: String,
        parent_tool_id: String,
        title: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        model: Option<String>,
    },
    /// Something that happened to the conversation, not said in it: a compaction, a
    /// command's output, another agent's report. `detail` is the output or the report,
    /// when there is one; `markdown` when it is prose to render, not raw output.
    Notice {
        id: String,
        text: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        detail: Option<String>,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        markdown: bool,
    },
}

impl ChatEvent {
    /// The replace key: events with equal keys are the same thing at different moments.
    pub fn key(&self) -> (&'static str, &str) {
        match self {
            ChatEvent::Message { id, .. } => ("message", id),
            ChatEvent::Thinking { id, .. } => ("thinking", id),
            ChatEvent::Tool { id, .. } => ("tool", id),
            ChatEvent::Plan { id, .. } => ("plan", id),
            ChatEvent::Subagent { id, .. } => ("subagent", id),
            ChatEvent::Notice { id, .. } => ("notice", id),
        }
    }
}
