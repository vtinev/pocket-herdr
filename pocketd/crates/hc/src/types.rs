use serde::Deserialize;
use std::collections::HashMap;

/// One 7501 status record. Words are the program's own.
#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct Status {
    pub state: String,
    #[serde(default)]
    pub kind: Option<String>,
    #[serde(default)]
    pub msg: Option<String>,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub progress: Option<u8>,
    #[serde(default)]
    pub app: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct Foreground {
    pub pid: i32,
    pub name: String,
    #[serde(default)]
    pub argv: Vec<String>,
    #[serde(default)]
    pub cwd: String,
}

/// The fields of herdr-core's terminal record that pocketd reads. Unknown fields are ignored.
#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct Terminal {
    pub address: String,
    #[serde(default)]
    pub argv: Vec<String>,
    #[serde(default)]
    pub cwd: String,
    #[serde(default)]
    pub created_ms: u64,
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub labels: HashMap<String, String>,
    /// `live` or `finished`.
    #[serde(default)]
    pub state: String,
    #[serde(default)]
    pub status: Option<Status>,
    #[serde(default)]
    pub status_ms: Option<u64>,
    #[serde(default)]
    pub foreground: Option<Foreground>,
    #[serde(default)]
    pub exit_code: Option<i32>,
    #[serde(default)]
    pub finished_ms: Option<u64>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ListResult {
    pub terminals: Vec<Terminal>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct SubscribeResult {
    pub seq: u64,
    pub terminals: Vec<Terminal>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ReadResult {
    pub text: String,
    #[serde(default)]
    pub complete: bool,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_recorded_terminal_list_with_status() {
        let raw = include_str!("../../../../fixtures/hc/terminal-list.json");
        let v: serde_json::Value = serde_json::from_str(raw).unwrap();
        let list: ListResult = serde_json::from_value(v["result"].clone()).unwrap();
        assert!(!list.terminals.is_empty());
        assert!(list.terminals.iter().any(|t| t
            .status
            .as_ref()
            .is_some_and(|s| s.app.as_deref() == Some("claude-code"))));
    }
}
