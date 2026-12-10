//! A view attaches at the terminal's own size, only reads, and says CLOSE when dropped.

use hc::view::{View, ViewEvent};
use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::sync::mpsc;
use std::thread;

fn frame(ch: u32, kind: u8, payload: &[u8]) -> Vec<u8> {
    let mut f = ch.to_le_bytes().to_vec();
    f.push(kind);
    f.extend_from_slice(&(payload.len() as u32).to_le_bytes());
    f.extend_from_slice(payload);
    f
}

/// What the fake saw after the attach: (channel, kind) of every frame, in order.
type Seen = mpsc::Receiver<(u32, u8)>;

/// A fake framed herdr-core that answers hello/get/attach, sends `script` on channel 7, then
/// reports each frame it receives until the client hangs up.
fn fake(dir: &std::path::Path, script: Vec<Vec<u8>>) -> (std::path::PathBuf, Seen, Receiver) {
    let path = dir.join("hc.sock");
    let listener = UnixListener::bind(&path).unwrap();
    let (tx, rx) = mpsc::channel();
    let (attach_tx, attach_rx) = mpsc::channel();
    thread::spawn(move || {
        let (conn, _) = listener.accept().unwrap();
        let mut w = conn.try_clone().unwrap();
        let mut r = BufReader::new(conn);
        let mut line = String::new();
        r.read_line(&mut line).unwrap();
        w.write_all(b"{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"framed\":true}}\n")
            .unwrap();
        loop {
            let (ch, kind, payload) = read(&mut r).unwrap();
            assert_eq!((ch, kind), (0, 0));
            let req: Value = serde_json::from_slice(&payload).unwrap();
            let result = if req["method"] == "terminal.get" {
                json!({"cols": 90, "rows": 30})
            } else {
                attach_tx.send(req["params"].clone()).unwrap();
                json!({"channel": 7})
            };
            let reply = json!({"jsonrpc": "2.0", "id": req["id"], "result": result});
            w.write_all(&frame(0, 0, reply.to_string().as_bytes()))
                .unwrap();
            if req["method"] == "terminal.attach" {
                break;
            }
        }
        for f in script {
            w.write_all(&f).unwrap();
        }
        while let Some((ch, kind, _)) = read(&mut r) {
            if tx.send((ch, kind)).is_err() {
                return;
            }
        }
    });
    (path, rx, attach_rx)
}

type Receiver = mpsc::Receiver<Value>;

fn read(r: &mut BufReader<UnixStream>) -> Option<(u32, u8, Vec<u8>)> {
    let mut hdr = [0u8; 9];
    r.read_exact(&mut hdr).ok()?;
    let len = u32::from_le_bytes(hdr[5..9].try_into().unwrap()) as usize;
    let mut payload = vec![0u8; len];
    r.read_exact(&mut payload).ok()?;
    Some((
        u32::from_le_bytes(hdr[0..4].try_into().unwrap()),
        hdr[4],
        payload,
    ))
}

#[tokio::test]
async fn view_never_writes() {
    let dir = tempfile::tempdir().unwrap();
    let (path, seen, attaches) = fake(
        dir.path(),
        vec![frame(7, 0, b"redraw"), frame(7, 0, b"more")],
    );
    let mut view = View::open(&path, "t1").await.unwrap();
    assert_eq!((view.cols, view.rows), (90, 30));
    assert_eq!(view.next().await, Some(ViewEvent::Data(b"redraw".to_vec())));
    assert_eq!(view.next().await, Some(ViewEvent::Data(b"more".to_vec())));
    drop(view);
    // Everything the fake received after the attach: a CLOSE and nothing else, no DATA.
    let all: Vec<(u32, u8)> = seen.iter().collect();
    assert_eq!(all, vec![(7, 2)]);
    let params = attaches.recv().unwrap();
    assert_eq!(
        params,
        json!({"terminal": "t1", "cols": 90, "rows": 30, "resumed": true})
    );
}

#[tokio::test]
async fn end_of_terminal_is_closed_with_its_reason() {
    let dir = tempfile::tempdir().unwrap();
    let close = json!({"exit_code": 1, "finished_ms": 5, "reason": "killed", "signal": null});
    let (path, _seen, _a) = fake(dir.path(), vec![frame(7, 2, close.to_string().as_bytes())]);
    let mut view = View::open(&path, "t1").await.unwrap();
    assert_eq!(
        view.next().await,
        Some(ViewEvent::Closed {
            reason: "killed".into()
        })
    );
    assert_eq!(view.next().await, None);
}
