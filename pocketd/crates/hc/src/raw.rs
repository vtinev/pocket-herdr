//! Typing straight into a terminal. `terminal.keys` waits for ~3 s of quiet before each
//! press, which makes a menu unusable; a framed `terminal.attach` delivers bytes at once.

use crate::HcError;
use serde_json::{json, Value};
use std::path::Path;
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixStream;

const DATA: u8 = 0;
const CLOSE: u8 = 2;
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
/// `resumed` keeps the attach from resizing the terminal to this viewer's size.
pub async fn type_bytes(socket: &Path, terminal: &str, bytes: &[u8]) -> Result<(), HcError> {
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

    let attach = json!({"jsonrpc": "2.0", "id": 2, "method": "terminal.attach",
        "params": {"terminal": terminal, "cols": 80, "rows": 24, "resumed": true}});
    write_frame(&mut write, 0, DATA, attach.to_string().as_bytes()).await?;
    let channel = loop {
        let (ch, kind, payload) = read_frame(&mut read).await?;
        if ch != 0 || kind != DATA {
            continue;
        }
        let v: Value =
            serde_json::from_slice(&payload).map_err(|e| HcError::Protocol(e.to_string()))?;
        if v["id"] != 2 {
            continue;
        }
        if let Some(e) = v.get("error") {
            return Err(HcError::Api {
                code: e["code"].as_i64().unwrap_or(0),
                message: e["message"].as_str().unwrap_or_default().into(),
                kind: e["data"]["kind"].as_str().map(Into::into),
            });
        }
        break v["result"]["channel"]
            .as_u64()
            .and_then(|c| u32::try_from(c).ok())
            .ok_or_else(|| HcError::Protocol("attach gave no channel".into()))?;
    };
    write_frame(&mut write, channel, DATA, bytes).await?;
    write_frame(&mut write, channel, CLOSE, &[]).await?;
    write.flush().await.map_err(io)
}

async fn write_frame<W: AsyncWriteExt + Unpin>(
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

async fn read_frame<R: AsyncReadExt + Unpin>(r: &mut R) -> Result<(u32, u8, Vec<u8>), HcError> {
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
