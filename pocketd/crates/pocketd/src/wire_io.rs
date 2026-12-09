//! Framing for the phone link: newline-delimited JSON-RPC 2.0 on stdout. stderr is the log.

use serde_json::{json, Value};
use tokio::io::{AsyncWriteExt, BufWriter};
use tokio::sync::mpsc;

pub const HELLO_REQUIRED: i64 = -32002;
pub const METHOD_NOT_FOUND: i64 = -32601;
pub const INVALID_PARAMS: i64 = -32602;
pub const VERSION_MISMATCH: i64 = -32010;
pub const PROMPT_CHANGED: i64 = -32020;
pub const NO_PROMPT: i64 = -32021;
/// A key or line was meant for a screen that is no longer what the terminal shows.
pub const SCREEN_CHANGED: i64 = -32023;
/// Something is waiting to be answered (or typed at the desk): keys and lines are refused.
pub const PROMPT_SHOWING: i64 = -32024;
/// A walk of keys that could not be confirmed by reading the screen: the prompt is still there.
pub const UNCONFIRMED: i64 = -32022;
pub const HC_NOT_RUNNING: i64 = -32030;
pub const HC_ERROR: i64 = -32050;
pub const NO_SUCH_TERMINAL: i64 = -32040;
pub const NO_CHAT: i64 = -32041;
pub const NO_LOG: i64 = -32042;
pub const LOG_UNREADABLE: i64 = -32043;

/// A JSON-RPC error to send back.
#[derive(Debug, Clone, PartialEq)]
pub struct RpcError {
    pub code: i64,
    pub message: String,
    pub data: Option<Value>,
}

impl RpcError {
    pub fn new(code: i64, message: impl Into<String>) -> RpcError {
        RpcError {
            code,
            message: message.into(),
            data: None,
        }
    }

    pub fn with_data(mut self, data: Value) -> RpcError {
        self.data = Some(data);
        self
    }
}

/// Everything pocketd says to the phone goes through here, one line at a time, in order.
#[derive(Clone)]
pub struct Out(mpsc::UnboundedSender<String>);

impl Out {
    /// Start the writer task. It ends when every `Out` is dropped.
    pub fn spawn_stdout() -> Out {
        let (tx, mut rx) = mpsc::unbounded_channel::<String>();
        tokio::spawn(async move {
            let mut stdout = BufWriter::new(tokio::io::stdout());
            while let Some(line) = rx.recv().await {
                if stdout.write_all(line.as_bytes()).await.is_err()
                    || stdout.write_all(b"\n").await.is_err()
                {
                    break;
                }
                // The phone waits on each line: do not hold it back in the buffer.
                if stdout.flush().await.is_err() {
                    break;
                }
            }
        });
        Out(tx)
    }

    pub fn response(&self, id: &Value, result: Value) {
        self.send(json!({"jsonrpc": "2.0", "id": id, "result": result}));
    }

    pub fn error(&self, id: &Value, e: &RpcError) {
        let mut error = json!({"code": e.code, "message": e.message});
        if let Some(data) = &e.data {
            error["data"] = data.clone();
        }
        self.send(json!({"jsonrpc": "2.0", "id": id, "error": error}));
    }

    pub fn notify(&self, method: &str, params: Value) {
        self.send(json!({"jsonrpc": "2.0", "method": method, "params": params}));
    }

    fn send(&self, v: Value) {
        // A closed channel means the phone is gone and the process is ending.
        let _ = self.0.send(v.to_string());
    }
}
