//! Claude Code: `~/.claude/projects/<slug>/<session>.jsonl`.

mod locate;
mod map;

pub use locate::{slug, ClaudeLocator};
pub use map::ClaudeMapper;
