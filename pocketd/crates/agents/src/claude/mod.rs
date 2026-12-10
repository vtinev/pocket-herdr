//! Claude Code: `~/.claude/projects/<slug>/<session>.jsonl`.

mod locate;
mod map;

pub use locate::{session_log, session_log_path, slug, subagent_log, ClaudeLocator};
pub use map::ClaudeMapper;
