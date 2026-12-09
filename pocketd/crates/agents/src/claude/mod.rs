//! Claude Code: `~/.claude/projects/<slug>/<session>.jsonl`.

mod locate;
mod map;

pub use locate::{slug, subagent_log, ClaudeLocator};
pub use map::ClaudeMapper;
