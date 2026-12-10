use crate::types::{SubscribeResult, Terminal};
use crate::HcError;
use serde::de::DeserializeOwned;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::ErrorKind;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::unix::{OwnedReadHalf, OwnedWriteHalf};
use tokio::net::UnixStream;
use tokio::sync::{mpsc, oneshot};

/// A notification from herdr-core: `event`, `heartbeat` or `missed`. The payload
/// shape of `event` is not documented in the schema, so consumers re-read the
/// terminals instead of trusting it.
#[derive(Debug, Clone, PartialEq)]
pub struct HcEvent {
    pub method: String,
    pub params: Value,
}

/// How long one call may wait for herdr-core: pocketd answers the phone one request at a
/// time, so a call that never answers must not hold up everything after it. 10 s, or
/// `POCKET_HC_TIMEOUT_MS` (tests).
pub(crate) fn call_timeout() -> std::time::Duration {
    static T: std::sync::OnceLock<std::time::Duration> = std::sync::OnceLock::new();
    *T.get_or_init(|| {
        let ms = std::env::var("POCKET_HC_TIMEOUT_MS")
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or(10_000);
        std::time::Duration::from_millis(ms)
    })
}

type Pending = Mutex<Option<HashMap<u64, oneshot::Sender<Result<Value, HcError>>>>>;

pub struct Hc {
    writer: tokio::sync::Mutex<OwnedWriteHalf>,
    /// `None` once the reader has ended: the connection is closed.
    pending: Arc<Pending>,
    next_id: AtomicU64,
}

impl Hc {
    pub async fn connect(path: &Path) -> Result<Hc, HcError> {
        let (hc, _events) = Hc::open(path).await?;
        Ok(hc)
    }

    async fn open(path: &Path) -> Result<(Hc, mpsc::UnboundedReceiver<HcEvent>), HcError> {
        let stream = UnixStream::connect(path)
            .await
            .map_err(|e| match e.kind() {
                ErrorKind::NotFound | ErrorKind::ConnectionRefused => {
                    HcError::NotRunning(path.to_path_buf())
                }
                _ => HcError::Io(e.to_string()),
            })?;
        let (read, write) = stream.into_split();
        let pending: Arc<Pending> = Arc::new(Mutex::new(Some(HashMap::new())));
        let (tx, rx) = mpsc::unbounded_channel();
        tokio::spawn(read_loop(read, pending.clone(), tx));
        let hc = Hc {
            writer: tokio::sync::Mutex::new(write),
            pending,
            next_id: AtomicU64::new(1),
        };
        hc.call::<Value>("hello", json!({"generation": 1})).await?;
        Ok((hc, rx))
    }

    pub async fn call<T: DeserializeOwned>(
        &self,
        method: &str,
        params: Value,
    ) -> Result<T, HcError> {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        let (tx, rx) = oneshot::channel();
        match self.pending.lock().unwrap().as_mut() {
            Some(map) => map.insert(id, tx),
            None => return Err(HcError::Closed),
        };
        let line = format!(
            "{}\n",
            json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params})
        );
        if let Err(e) = self.writer.lock().await.write_all(line.as_bytes()).await {
            if let Some(map) = self.pending.lock().unwrap().as_mut() {
                map.remove(&id);
            }
            return Err(HcError::Io(e.to_string()));
        }
        let Ok(answer) = tokio::time::timeout(call_timeout(), rx).await else {
            if let Some(map) = self.pending.lock().unwrap().as_mut() {
                map.remove(&id);
            }
            return Err(HcError::Timeout(method.to_string()));
        };
        let value = answer.map_err(|_| HcError::Closed)??;
        serde_json::from_value(value).map_err(|e| HcError::Protocol(format!("{method}: {e}")))
    }

    /// Own connection: the snapshot, then every notification in order. Dropping
    /// the returned stream closes the connection.
    pub async fn subscribe(
        path: &Path,
        params: Value,
    ) -> Result<(Vec<Terminal>, EventStream), HcError> {
        let (hc, rx) = Hc::open(path).await?;
        let snap: SubscribeResult = hc.call("events.subscribe", params).await?;
        Ok((snap.terminals, EventStream { rx, _hc: hc }))
    }
}

/// Notifications from a subscription. Owns the connection that carries them.
pub struct EventStream {
    rx: mpsc::UnboundedReceiver<HcEvent>,
    _hc: Hc,
}

impl EventStream {
    /// The next notification, or `None` when the connection has closed.
    pub async fn recv(&mut self) -> Option<HcEvent> {
        self.rx.recv().await
    }
}

async fn read_loop(
    read: OwnedReadHalf,
    pending: Arc<Pending>,
    events: mpsc::UnboundedSender<HcEvent>,
) {
    let mut lines = BufReader::new(read).lines();
    let mut end = HcError::Closed;
    loop {
        let line = match lines.next_line().await {
            Ok(Some(l)) => l,
            Ok(None) => break,
            Err(e) => {
                end = HcError::Io(e.to_string());
                break;
            }
        };
        if line.trim().is_empty() {
            continue;
        }
        let Ok(msg) = serde_json::from_str::<Value>(&line) else {
            end = HcError::Protocol(format!("not json: {line}"));
            break;
        };
        match (
            msg.get("id").and_then(Value::as_u64),
            msg.get("method").and_then(Value::as_str),
        ) {
            (Some(id), None) => {
                let result = match msg.get("error") {
                    Some(e) => Err(HcError::Api {
                        code: e["code"].as_i64().unwrap_or(0),
                        message: e["message"].as_str().unwrap_or("").to_string(),
                        kind: e["data"]["kind"].as_str().map(str::to_string),
                    }),
                    None => Ok(msg.get("result").cloned().unwrap_or(Value::Null)),
                };
                let tx = pending.lock().unwrap().as_mut().and_then(|m| m.remove(&id));
                if let Some(tx) = tx {
                    let _ = tx.send(result);
                }
            }
            (None, Some(method)) => {
                let _ = events.send(HcEvent {
                    method: method.to_string(),
                    params: msg["params"].clone(),
                });
            }
            _ => {}
        }
    }
    if let Some(map) = pending.lock().unwrap().take() {
        for (_, tx) in map {
            let _ = tx.send(Err(end.clone()));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::net::UnixListener;

    /// Answers `hello` itself, then runs `script` on each following request line.
    /// `script(method, id)` returns the lines to write back.
    async fn fake(
        dir: &tempfile::TempDir,
        script: impl Fn(&str, &Value) -> Vec<Value> + Send + 'static,
    ) -> std::path::PathBuf {
        let path = dir.path().join("fake.sock");
        let listener = UnixListener::bind(&path).unwrap();
        tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let (r, mut w) = stream.into_split();
            let mut lines = BufReader::new(r).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                let req: Value = serde_json::from_str(&line).unwrap();
                let method = req["method"].as_str().unwrap().to_string();
                let out = if method == "hello" {
                    vec![json!({"jsonrpc":"2.0","id":req["id"],"result":{"generation":1}})]
                } else {
                    script(&method, &req["id"])
                };
                for v in out {
                    if v == Value::Null {
                        return; // drop the connection
                    }
                    w.write_all(format!("{v}\n").as_bytes()).await.unwrap();
                }
            }
        });
        path
    }

    #[tokio::test]
    async fn call_roundtrips_result() {
        let dir = tempfile::tempdir().unwrap();
        let path = fake(&dir, |_, id| {
            vec![json!({"jsonrpc":"2.0","id":id,"result":{"ok":7}})]
        })
        .await;
        let hc = Hc::connect(&path).await.unwrap();
        let v: Value = hc.call("server.status", json!({})).await.unwrap();
        assert_eq!(v, json!({"ok":7}));
    }

    #[tokio::test]
    async fn call_maps_jsonrpc_error_to_api() {
        let dir = tempfile::tempdir().unwrap();
        let path = fake(&dir, |_, id| {
            vec![json!({"jsonrpc":"2.0","id":id,"error":{"code":-32601,"message":"nope","data":{"kind":"not_found"}}})]
        })
        .await;
        let hc = Hc::connect(&path).await.unwrap();
        let err = hc.call::<Value>("x.y", json!({})).await.unwrap_err();
        assert_eq!(
            err,
            HcError::Api {
                code: -32601,
                message: "nope".into(),
                kind: Some("not_found".into())
            }
        );
    }

    #[tokio::test]
    async fn closed_socket_fails_pending_calls_with_closed() {
        let dir = tempfile::tempdir().unwrap();
        let path = fake(&dir, |_, _| vec![Value::Null]).await;
        let hc = Hc::connect(&path).await.unwrap();
        let err = hc
            .call::<Value>("terminal.list", json!({}))
            .await
            .unwrap_err();
        assert_eq!(err, HcError::Closed);
    }

    #[tokio::test]
    async fn subscribe_yields_snapshot_then_events_in_order() {
        let dir = tempfile::tempdir().unwrap();
        let path = fake(&dir, |m, id| {
            assert_eq!(m, "events.subscribe");
            vec![
                json!({"jsonrpc":"2.0","id":id,"result":{"seq":5,"terminals":[{"address":"t1","cwd":"/w"}]}}),
                json!({"jsonrpc":"2.0","method":"event","params":{"seq":6,"n":1}}),
                json!({"jsonrpc":"2.0","method":"heartbeat","params":{"seq":6}}),
                json!({"jsonrpc":"2.0","method":"event","params":{"seq":7,"n":2}}),
            ]
        })
        .await;
        let (snap, mut rx) = Hc::subscribe(&path, json!({})).await.unwrap();
        assert_eq!(snap.len(), 1);
        assert_eq!(snap[0].address, "t1");
        let mut got = Vec::new();
        for _ in 0..3 {
            got.push(rx.recv().await.unwrap());
        }
        let methods: Vec<_> = got.iter().map(|e| e.method.as_str()).collect();
        assert_eq!(methods, ["event", "heartbeat", "event"]);
        assert_eq!(got[2].params["n"], 2);
    }

    #[tokio::test]
    async fn missing_socket_is_not_running() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("absent.sock");
        let err = Hc::connect(&path).await.err().unwrap();
        assert_eq!(err, HcError::NotRunning(path));
    }
}
