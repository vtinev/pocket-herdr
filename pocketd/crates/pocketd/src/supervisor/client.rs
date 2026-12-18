//! The async side of the supervisor's wire, for `serve`: the same frames (a 4-byte
//! big-endian length, then one JSON object), the same runtime directory, `hello` first.
//! One connection per use: the socket is local and the supervisor takes 16 at once.

use super::{socket_path, MAX_REQUEST, MAX_WRITE, VERSION};
use serde_json::{json, Value};
use std::io;
use std::path::Path;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::UnixStream;

/// The largest reply read: a `read` carries up to 64 KiB of output as a JSON array.
const MAX_REPLY: usize = 4 * 1024 * 1024;
/// How long one call may take. `stop` waits up to 5 s for SIGTERM, then 5 s for SIGKILL.
const CALL_TIMEOUT: Duration = Duration::from_secs(15);

#[derive(Debug)]
pub enum SupervisorError {
    /// No supervisor listens in the runtime directory.
    NotRunning,
    /// It speaks another version of the wire.
    Version { supported: u64, pid: Option<u64> },
    /// It answered, and said no.
    Refused(String),
    /// The connection failed or timed out.
    Io(String),
}

impl SupervisorError {
    pub fn message(&self) -> String {
        match self {
            SupervisorError::NotRunning => "PocketDevDesk's supervisor isn't running".into(),
            // Never stopped for the person: its sessions are theirs to end first.
            SupervisorError::Version { supported, pid } => format!(
                "Ovchar's supervisor is from another pocketd (version {supported}, this one \
                 {VERSION}). End its sessions, then stop it with `kill {}` on the machine, \
                 and start Ovchar again",
                pid.map_or("<its pid>".into(), |p| p.to_string())
            ),
            SupervisorError::Refused(e) => e.clone(),
            SupervisorError::Io(e) => format!("the supervisor isn't answering: {e}"),
        }
    }
}

fn io_error(e: io::Error) -> SupervisorError {
    SupervisorError::Io(e.to_string())
}

pub struct Client {
    stream: UnixStream,
    /// The supervisor's generation, from `hello`: ids of another one are not its own.
    pub generation: u64,
}

impl Client {
    /// Connects to the supervisor in `dir` and says hello. Starts nothing.
    pub async fn connect(dir: &Path) -> Result<Client, SupervisorError> {
        let stream = match UnixStream::connect(socket_path(dir)).await {
            Ok(s) => s,
            Err(e)
                if matches!(
                    e.kind(),
                    io::ErrorKind::NotFound | io::ErrorKind::ConnectionRefused
                ) =>
            {
                return Err(SupervisorError::NotRunning)
            }
            Err(e) => return Err(io_error(e)),
        };
        let mut c = Client {
            stream,
            generation: 0,
        };
        let hello = c
            .exchange(&json!({"op": "hello", "version": VERSION}))
            .await?;
        if hello["ok"] != true {
            if let Some(supported) = hello["supported"].as_u64() {
                return Err(SupervisorError::Version {
                    supported,
                    pid: hello["pid"].as_u64(),
                });
            }
            return Err(refused(&hello));
        }
        c.generation = hello["generation"].as_u64().unwrap_or(0);
        Ok(c)
    }

    /// One request and its reply, whatever the reply says.
    async fn exchange(&mut self, req: &Value) -> Result<Value, SupervisorError> {
        let body = serde_json::to_vec(req).map_err(|e| SupervisorError::Io(e.to_string()))?;
        if body.len() > MAX_REQUEST {
            return Err(SupervisorError::Refused("request too large".into()));
        }
        let call = async {
            self.stream
                .write_all(&(body.len() as u32).to_be_bytes())
                .await?;
            self.stream.write_all(&body).await?;
            let mut len = [0u8; 4];
            self.stream.read_exact(&mut len).await?;
            let len = u32::from_be_bytes(len) as usize;
            if len > MAX_REPLY {
                return Err(io::Error::other("reply too large"));
            }
            let mut reply = vec![0u8; len];
            self.stream.read_exact(&mut reply).await?;
            serde_json::from_slice::<Value>(&reply).map_err(io::Error::other)
        };
        match tokio::time::timeout(CALL_TIMEOUT, call).await {
            Ok(r) => r.map_err(io_error),
            Err(_) => Err(SupervisorError::Io("timed out".into())),
        }
    }

    /// A request whose reply must say `ok`.
    async fn call(&mut self, req: Value) -> Result<Value, SupervisorError> {
        let reply = self.exchange(&req).await?;
        if reply["ok"] == true {
            Ok(reply)
        } else {
            Err(refused(&reply))
        }
    }

    /// `{generation, sessions: [...], lost: [...]}`.
    pub async fn list(&mut self) -> Result<Value, SupervisorError> {
        self.call(json!({"op": "list"})).await
    }

    /// `{id, generation, pid}` of a new session running `argv` in `cwd`.
    /// Starts `argv` in `cwd`. The same `request` again in this generation answers the
    /// session it started, never a second one.
    pub async fn launch(
        &mut self,
        argv: &[String],
        cwd: &str,
        label: &str,
        request: Option<&str>,
    ) -> Result<Value, SupervisorError> {
        self.call(
            json!({"op": "launch", "argv": argv, "cwd": cwd, "label": label,
                         "request": request}),
        )
        .await
    }

    /// Output of `id` from byte `since`: `{start, end, bytes, exit}`.
    // Read by the terminal view in step 2 of docs/plans/standalone.md.
    #[allow(dead_code)]
    pub async fn read(&mut self, id: &str, since: u64) -> Result<Value, SupervisorError> {
        self.call(json!({"op": "read", "id": id, "since": since}))
            .await
    }

    /// Types `bytes` into `id`, in pieces the supervisor takes. A failure says whether some
    /// may have landed (`true` once a piece was sent).
    pub async fn write(&mut self, id: &str, bytes: &[u8]) -> Result<(), (SupervisorError, bool)> {
        let mut sent = false;
        for piece in bytes.chunks(MAX_WRITE) {
            match self
                .call(json!({"op": "write", "id": id, "bytes": piece}))
                .await
            {
                Ok(_) => sent = true,
                // An answer that says no: this piece did not land.
                Err(e @ SupervisorError::Refused(_)) => return Err((e, sent)),
                // No answer: it may have.
                Err(e) => return Err((e, true)),
            }
        }
        Ok(())
    }

    /// The screen of `id` as a terminal shows it: `{text, formatted, cols, rows, x, y}`,
    /// `formatted` one row each with its colours.
    pub async fn screen(&mut self, id: &str) -> Result<Value, SupervisorError> {
        self.call(json!({"op": "screen", "id": id})).await
    }

    /// Ends `id`, its own child only: `{code, signal}`.
    pub async fn stop(&mut self, id: &str) -> Result<Value, SupervisorError> {
        self.call(json!({"op": "stop", "id": id})).await
    }
}

fn refused(reply: &Value) -> SupervisorError {
    SupervisorError::Refused(
        reply["error"]
            .as_str()
            .unwrap_or("the supervisor refused")
            .to_string(),
    )
}
