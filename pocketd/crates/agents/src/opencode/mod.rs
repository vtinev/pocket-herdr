//! OpenCode: sessions live in SQLite (`~/.local/share/opencode/opencode.db`), not in a
//! log. pocketd mirrors a session's rows, as they change, into an append-only JSONL file
//! under `~/.pocketdevdesk/opencode/`, and reads that like any other agent's log: one
//! line per row version, `{"k":"m"|"p", "id", "m"?, "data"}`.

mod db;
mod locate;
mod map;

pub use db::{is_mirror, sync};
pub use locate::{newest_session, OpencodeLocator};
pub use map::OpencodeMapper;
