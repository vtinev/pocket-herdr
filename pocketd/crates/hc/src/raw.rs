//! Typing straight into a terminal. `terminal.keys` waits for ~3 s of quiet before each
//! press, which makes a menu unusable; a framed `terminal.attach` delivers bytes at once.

use crate::HcError;
use serde_json::{json, Value};
use std::path::Path;
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::unix::{OwnedReadHalf, OwnedWriteHalf};
use tokio::net::UnixStream;

pub(crate) const DATA: u8 = 0;
pub(crate) const CLOSE: u8 = 2;
const MAX_FRAME: usize = 1 << 20;

/// The bytes a key sends, for the keys a command's panel needs.
pub fn key_bytes(key: &str) -> Option<&'static [u8]> {
    Some(match key {
        "up" => b"\x1b[A",
        "down" => b"\x1b[B",
        "right" => b"\x1b[C",
        "left" => b"\x1b[D",
        "enter" => b"\r",
        "esc" => b"\x1b",
        "tab" => b"\t",
        "space" => b" ",
        _ => return None,
    })
}

/// Types `bytes` into `terminal` through a short-lived framed attach on its own connection.
/// The attach takes the terminal's own size: any other size, once typing makes this viewer
/// active, resized the terminal while it was attached, and the agent redrew its menu at that
/// width and left old lines on screen.
///
/// It hangs up only once hc has answered a request sent after the bytes: hc handles one
/// connection's frames in order, and on a busy terminal it drops typed bytes it has not
/// handled yet when the client hangs up (seen on the owner's long Claude sessions).
pub async fn type_bytes(socket: &Path, terminal: &str, bytes: &[u8]) -> Result<(), HcError> {
    type_bytes_or_untyped(socket, terminal, bytes)
        .await
        .map_err(|(e, _)| e)
}

/// As [`type_bytes`]; a failure also says whether the bytes may have landed (`true` once
/// they were written): only bytes that surely did not may be typed again another way.
pub async fn type_bytes_or_untyped(
    socket: &Path,
    terminal: &str,
    bytes: &[u8],
) -> Result<(), (HcError, bool)> {
    let io = |e: std::io::Error| (HcError::Io(e.to_string()), true);
    // Bounded like every hc call: a stalled hc must not freeze pocketd.
    let bound = crate::rpc::call_timeout();
    let late = || HcError::Timeout("terminal.attach".into());
    let (mut read, mut write, channel, _size) =
        tokio::time::timeout(bound, attach(socket, terminal))
            .await
            .map_err(|_| (late(), false))?
            .map_err(|e| (e, false))?;
    write_frame(&mut write, channel, DATA, bytes)
        .await
        .map_err(|e| (e, true))?;
    let handled = json!({"jsonrpc": "2.0", "id": 4, "method": "terminal.get",
        "params": {"terminal": terminal}});
    tokio::time::timeout(bound, call(&mut read, &mut write, 4, &handled))
        .await
        .map_err(|_| (late(), true))?
        .map_err(|e| (e, true))?;
    write_frame(&mut write, channel, CLOSE, &[])
        .await
        .map_err(|e| (e, true))?;
    write.flush().await.map_err(io)
}

/// A framed connection with `terminal` attached at its own size: the read half (buffered,
/// at the first frame after the attach reply), the write half, the attach's channel and
/// the `(cols, rows)` it was attached at.
pub(crate) async fn attach(
    socket: &Path,
    terminal: &str,
) -> Result<(BufReader<OwnedReadHalf>, OwnedWriteHalf, u32, (u16, u16)), HcError> {
    let io = |e: std::io::Error| HcError::Io(e.to_string());
    let stream = UnixStream::connect(socket)
        .await
        .map_err(|_| HcError::NotRunning(socket.to_path_buf()))?;
    let (read, mut write) = stream.into_split();
    let mut read = BufReader::new(read);

    let hello = json!({"jsonrpc": "2.0", "id": 1, "method": "hello",
        "params": {"generation": 1, "framed": true}});
    write
        .write_all(format!("{hello}\n").as_bytes())
        .await
        .map_err(io)?;
    let mut line = String::new();
    read.read_line(&mut line).await.map_err(io)?;
    let reply: Value = serde_json::from_str(&line).map_err(|e| HcError::Protocol(e.to_string()))?;
    if reply["result"]["framed"] != true {
        return Err(HcError::Protocol("framed mode refused".into()));
    }

    let get = json!({"jsonrpc": "2.0", "id": 2, "method": "terminal.get",
        "params": {"terminal": terminal}});
    let facts = call(&mut read, &mut write, 2, &get).await?;
    let size = |k: &str| facts[k].as_u64().and_then(|n| u16::try_from(n).ok());
    let (Some(cols), Some(rows)) = (size("cols"), size("rows")) else {
        return Err(HcError::Protocol("terminal.get gave no size".into()));
    };

    let attach = json!({"jsonrpc": "2.0", "id": 3, "method": "terminal.attach",
        "params": {"terminal": terminal, "cols": cols, "rows": rows, "resumed": true}});
    let channel = call(&mut read, &mut write, 3, &attach).await?["channel"]
        .as_u64()
        .and_then(|c| u32::try_from(c).ok())
        .ok_or_else(|| HcError::Protocol("attach gave no channel".into()))?;
    Ok((read, write, channel, (cols, rows)))
}

/// One JSON-RPC call on framed channel 0; its `result`.
async fn call<R, W>(read: &mut R, write: &mut W, id: u64, req: &Value) -> Result<Value, HcError>
where
    R: AsyncReadExt + Unpin,
    W: AsyncWriteExt + Unpin,
{
    write_frame(write, 0, DATA, req.to_string().as_bytes()).await?;
    loop {
        let (ch, kind, payload) = read_frame(read).await?;
        if ch != 0 || kind != DATA {
            continue;
        }
        let v: Value =
            serde_json::from_slice(&payload).map_err(|e| HcError::Protocol(e.to_string()))?;
        if v["id"] != id {
            continue;
        }
        if let Some(e) = v.get("error") {
            return Err(HcError::Api {
                code: e["code"].as_i64().unwrap_or(0),
                message: e["message"].as_str().unwrap_or_default().into(),
                kind: e["data"]["kind"].as_str().map(Into::into),
            });
        }
        return Ok(v["result"].clone());
    }
}

pub(crate) async fn write_frame<W: AsyncWriteExt + Unpin>(
    w: &mut W,
    channel: u32,
    kind: u8,
    payload: &[u8],
) -> Result<(), HcError> {
    let len =
        u32::try_from(payload.len()).map_err(|_| HcError::Protocol("frame too big".into()))?;
    let mut f = Vec::with_capacity(9 + payload.len());
    f.extend_from_slice(&channel.to_le_bytes());
    f.push(kind);
    f.extend_from_slice(&len.to_le_bytes());
    f.extend_from_slice(payload);
    w.write_all(&f)
        .await
        .map_err(|e| HcError::Io(e.to_string()))
}

pub(crate) async fn read_frame<R: AsyncReadExt + Unpin>(
    r: &mut R,
) -> Result<(u32, u8, Vec<u8>), HcError> {
    let io = |e: std::io::Error| HcError::Io(e.to_string());
    let mut hdr = [0u8; 9];
    r.read_exact(&mut hdr).await.map_err(io)?;
    let ch = u32::from_le_bytes([hdr[0], hdr[1], hdr[2], hdr[3]]);
    let len = u32::from_le_bytes([hdr[5], hdr[6], hdr[7], hdr[8]]) as usize;
    if len > MAX_FRAME {
        return Err(HcError::Protocol("frame too big".into()));
    }
    let mut payload = vec![0u8; len];
    r.read_exact(&mut payload).await.map_err(io)?;
    Ok((ch, hdr[4], payload))
}
