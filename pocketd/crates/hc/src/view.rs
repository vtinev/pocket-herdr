//! Watching a terminal: a framed attach that only reads. The attach is at the terminal's own
//! size (another size can resize the desk) with `resumed: true` (the program is not told a
//! client came back), and nothing is ever written to it but the CLOSE when the view is dropped.

use crate::raw::{attach, read_frame, CLOSE, DATA};
use crate::HcError;
use serde_json::Value;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use tokio::net::unix::OwnedWriteHalf;
use tokio::sync::mpsc;
use tokio::task::JoinHandle;

#[derive(Debug, Clone, PartialEq)]
pub enum ViewEvent {
    /// Terminal output; the first is a full redraw.
    Data(Vec<u8>),
    /// The terminal ended, or the connection to hc was lost (`reason` "lost").
    Closed { reason: String },
}

pub struct View {
    /// The size the view was attached at.
    pub cols: u16,
    pub rows: u16,
    events: mpsc::Receiver<ViewEvent>,
    write: OwnedWriteHalf,
    channel: u32,
    reader: JoinHandle<()>,
    done: bool,
    /// Output frames taken off the socket, whether or not `next` has given them yet.
    received: Arc<AtomicU64>,
}

impl View {
    pub async fn open(socket: &Path, terminal: &str) -> Result<View, HcError> {
        let (mut read, write, channel, (cols, rows)) = attach(socket, terminal).await?;
        let (tx, events) = mpsc::channel(64);
        // Frames are read on their own task: `next` can then be dropped half-way (a timer won
        // the race) without losing half a frame.
        let received = Arc::new(AtomicU64::new(0));
        let count = received.clone();
        let reader = tokio::spawn(async move {
            loop {
                let ev = match read_frame(&mut read).await {
                    Ok((ch, DATA, payload)) if ch == channel => {
                        count.fetch_add(1, Ordering::SeqCst);
                        ViewEvent::Data(payload)
                    }
                    Ok((ch, CLOSE, payload)) if ch == channel => ViewEvent::Closed {
                        reason: serde_json::from_slice::<Value>(&payload)
                            .ok()
                            .and_then(|v| v["reason"].as_str().map(str::to_string))
                            .unwrap_or_else(|| "ended".into()),
                    },
                    Ok(_) => continue,
                    Err(_) => ViewEvent::Closed {
                        reason: "lost".into(),
                    },
                };
                let last = matches!(ev, ViewEvent::Closed { .. });
                if tx.send(ev).await.is_err() || last {
                    return;
                }
            }
        });
        Ok(View {
            cols,
            rows,
            events,
            write,
            channel,
            reader,
            done: false,
            received,
        })
    }

    /// How many output frames have reached this process so far. Compared before and after a
    /// read of the screen, and with the frames `next` gave, it tells whether output the phone
    /// has not been sent could be in what was read.
    pub fn received(&self) -> u64 {
        self.received.load(Ordering::SeqCst)
    }

    /// The next event; `None` once `Closed` was given. Safe to drop half-way.
    pub async fn next(&mut self) -> Option<ViewEvent> {
        if self.done {
            return None;
        }
        let ev = self.events.recv().await.unwrap_or(ViewEvent::Closed {
            reason: "lost".into(),
        });
        self.done = matches!(ev, ViewEvent::Closed { .. });
        Some(ev)
    }
}

impl Drop for View {
    fn drop(&mut self) {
        self.reader.abort();
        // CLOSE: 9 bytes, written without waiting. The socket closes right after anyway.
        let mut f = Vec::with_capacity(9);
        f.extend_from_slice(&self.channel.to_le_bytes());
        f.push(CLOSE);
        f.extend_from_slice(&0u32.to_le_bytes());
        let _ = self.write.try_write(&f);
    }
}
