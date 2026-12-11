//! What pocketd knows about coding agents: the phone wire types, how an hc terminal
//! becomes an agent, and how session logs become chat events.

mod agent;
pub mod agy;
pub mod ask;
pub mod chat;
pub mod claude;
pub mod codex;
pub mod commands;
pub mod live;
mod log;
pub mod models;
pub mod opencode;
pub mod proc;
mod text;
mod toolcall;
mod wire;

pub use agent::agent_from_terminal;
pub use log::{read_from, read_lines, LogLine};
pub use text::{parse_iso_ms, same_message, tail_bytes, unwrap_pasted, TOOL_OUTPUT_TAIL};
pub use wire::*;

use hc::types::Terminal;
use std::collections::HashSet;
use std::path::{Path, PathBuf};

/// Turns one line of an agent's session log into chat events. Stateful: a tool
/// result needs the tool call it answers.
pub trait Mapper: Send {
    fn map_line(&mut self, line: &str) -> Vec<ChatEvent>;
    /// The model the conversation runs on, as of the lines read so far.
    fn model(&self) -> Option<&str> {
        None
    }
}

/// Finds the session log of the agent running in a terminal.
pub trait Locator: Send + Sync {
    /// `taken` holds the logs other terminals already use.
    fn locate(&self, t: &Terminal, taken: &HashSet<PathBuf>, home: &Path) -> Option<PathBuf>;

    /// Like `locate`, for an agent that had no log when its chat opened: only a log that
    /// provably began with this terminal, never a guess such as the newest file, which may
    /// be another agent's. Locators that cannot tell fall back to `locate`.
    fn locate_started(
        &self,
        t: &Terminal,
        taken: &HashSet<PathBuf>,
        home: &Path,
    ) -> Option<PathBuf> {
        self.locate(t, taken, home)
    }
}
