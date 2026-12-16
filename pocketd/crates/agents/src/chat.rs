use crate::{read_lines, tail_start, ChatEvent, Cursor, Mapper};
use std::collections::HashMap;
use std::io;
use std::path::PathBuf;

/// A window of a chat: what the phone shows, and where it stands.
#[derive(Debug, Clone, PartialEq)]
pub struct Page {
    pub events: Vec<ChatEvent>,
    /// Where the first event of this page begins: pass it to `older` for the page before.
    pub start: Cursor,
    /// The end of the log as read: pass it to `resume` after a reconnect.
    pub cursor: Cursor,
    pub has_older: bool,
}

struct Item {
    event: ChatEvent,
    /// Where in the log this event first appeared.
    first: u64,
}

/// One agent's conversation: its log, mapped to chat events, with replace-by-key
/// compaction (a tool's result replaces its start).
pub struct ChatSource {
    path: PathBuf,
    mapper: Box<dyn Mapper>,
    items: Vec<Item>,
    index: HashMap<(&'static str, String), usize>,
    offset: u64,
    loaded: bool,
    /// Events from a `resume` that the phone has not seen yet.
    pending: Vec<ChatEvent>,
}

impl ChatSource {
    pub fn new(path: PathBuf, mapper: Box<dyn Mapper>) -> ChatSource {
        ChatSource {
            path,
            mapper,
            items: Vec::new(),
            index: HashMap::new(),
            offset: 0,
            loaded: false,
            pending: Vec::new(),
        }
    }

    /// Reconnect: rebuild the mapper's state from the whole log, but report only
    /// what the log gained from `cursor` on (no gap, no duplicate).
    pub fn resume(
        path: PathBuf,
        mapper: Box<dyn Mapper>,
        cursor: &Cursor,
    ) -> io::Result<ChatSource> {
        let mut source = ChatSource::new(path, mapper);
        let produced = source.ingest()?;
        // A cursor into another file or past the end means the log was replaced: send it all.
        let same_file = cursor.file == source.file() && cursor.offset <= source.offset;
        source.pending = produced
            .into_iter()
            .filter(|(_, start)| !same_file || *start >= cursor.offset)
            .map(|(e, _)| e)
            .collect();
        Ok(source)
    }

    /// Before the first read: read only the last `max_bytes` of the log, from the first
    /// whole line in them. For a transcript or a summary, never for a chat the phone pages
    /// back through (its earlier events would be missing).
    pub fn skip_to_tail(&mut self, max_bytes: u64) -> io::Result<()> {
        if !self.loaded {
            self.offset = tail_start(&self.path, max_bytes)?;
        }
        Ok(())
    }

    /// The model the conversation runs on, when its log says.
    pub fn model(&self) -> Option<&str> {
        self.mapper.model()
    }

    fn file(&self) -> String {
        self.path.to_string_lossy().into_owned()
    }

    fn cursor(&self) -> Cursor {
        Cursor {
            file: self.file(),
            offset: self.offset,
        }
    }

    /// Read what the log gained and fold it in. Returns each produced event with the
    /// start of the line that produced it.
    fn ingest(&mut self) -> io::Result<Vec<(ChatEvent, u64)>> {
        let (lines, end) = read_lines(&self.path, self.offset)?;
        self.offset = end;
        self.loaded = true;
        let mut produced = Vec::new();
        for line in lines {
            for event in self.mapper.map_line(&line.text) {
                let key = {
                    let (kind, id) = event.key();
                    (kind, id.to_string())
                };
                match self.index.get(&key) {
                    Some(&i) => self.items[i].event = event.clone(),
                    None => {
                        self.index.insert(key, self.items.len());
                        self.items.push(Item {
                            event: event.clone(),
                            first: line.start,
                        });
                    }
                }
                produced.push((event, line.start));
            }
        }
        Ok(produced)
    }

    /// The last `n` events of the conversation.
    pub fn window(&mut self, n: usize) -> io::Result<Page> {
        if !self.loaded {
            self.ingest()?;
        }
        let from = self.items.len().saturating_sub(n);
        Ok(self.page(from, self.items.len()))
    }

    fn page(&self, from: usize, to: usize) -> Page {
        Page {
            events: self.items[from..to]
                .iter()
                .map(|i| i.event.clone())
                .collect(),
            start: Cursor {
                file: self.file(),
                offset: self.items.get(from).map_or(self.offset, |i| i.first),
            },
            cursor: self.cursor(),
            has_older: from > 0,
        }
    }

    /// What the log gained since the last `window`, `poll` or `resume`.
    pub fn poll(&mut self) -> io::Result<(Vec<ChatEvent>, Cursor)> {
        let mut events = std::mem::take(&mut self.pending);
        events.extend(self.ingest()?.into_iter().map(|(e, _)| e));
        Ok((events, self.cursor()))
    }

    /// The `n` events before the one that begins at `before`.
    pub fn older(&self, before: &Cursor, n: usize) -> Page {
        let to = self
            .items
            .iter()
            .position(|i| i.first >= before.offset)
            .unwrap_or(self.items.len());
        let from = to.saturating_sub(n);
        self.page(from, to)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Role;
    use std::io::Write;

    /// Every line `m<N>` is one agent message with that text.
    struct LineMapper;
    impl Mapper for LineMapper {
        fn map_line(&mut self, line: &str) -> Vec<ChatEvent> {
            if line.starts_with('m') {
                vec![ChatEvent::Message {
                    id: line.to_string(),
                    role: Role::Agent,
                    text: line.to_string(),
                }]
            } else {
                Vec::new()
            }
        }
    }

    fn ids(events: &[ChatEvent]) -> Vec<String> {
        events.iter().map(|e| e.key().1.to_string()).collect()
    }

    fn log_with(lines: usize) -> (tempfile::TempDir, PathBuf) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("log.jsonl");
        let mut f = std::fs::File::create(&path).unwrap();
        for i in 0..lines {
            writeln!(f, "m{i}").unwrap();
        }
        (dir, path)
    }

    #[test]
    fn initial_window_is_last_300() {
        let (_d, path) = log_with(1000);
        let mut src = ChatSource::new(path, Box::new(LineMapper));
        let page = src.window(300).unwrap();
        assert_eq!(page.events.len(), 300);
        assert!(page.has_older);
        assert_eq!(ids(&page.events)[0], "m700");
        assert_eq!(ids(&page.events)[299], "m999");
    }

    #[test]
    fn small_log_has_no_older() {
        let (_d, path) = log_with(5);
        let page = ChatSource::new(path, Box::new(LineMapper))
            .window(300)
            .unwrap();
        assert_eq!(page.events.len(), 5);
        assert!(!page.has_older);
    }

    #[test]
    fn resume_from_cursor_has_no_gap_or_duplicate() {
        let (_d, path) = log_with(10);
        let mut src = ChatSource::new(path.clone(), Box::new(LineMapper));
        let page = src.window(300).unwrap();
        let cursor = page.cursor.clone();

        let mut f = std::fs::OpenOptions::new()
            .append(true)
            .open(&path)
            .unwrap();
        f.write_all(b"m10\nm11\nm12\nm13\nm14\nm15-par").unwrap();
        let (got, _) = src.poll().unwrap();
        assert_eq!(ids(&got), ["m10", "m11", "m12", "m13", "m14"]);
        f.write_all(b"tial\nm16\n").unwrap();
        let (got, _) = src.poll().unwrap();
        assert_eq!(ids(&got), ["m15-partial", "m16"]);

        // The phone dropped after the first window: a new source resumes from that cursor.
        let mut resumed = ChatSource::resume(path, Box::new(LineMapper), &cursor).unwrap();
        let (got, _) = resumed.poll().unwrap();
        assert_eq!(
            ids(&got),
            ["m10", "m11", "m12", "m13", "m14", "m15-partial", "m16"]
        );
    }

    #[test]
    fn resume_with_a_cursor_from_another_file_sends_everything() {
        let (_d, path) = log_with(3);
        let stale = Cursor {
            file: "/elsewhere.jsonl".into(),
            offset: 9999,
        };
        let mut resumed = ChatSource::resume(path, Box::new(LineMapper), &stale).unwrap();
        assert_eq!(ids(&resumed.poll().unwrap().0), ["m0", "m1", "m2"]);
    }

    #[test]
    fn older_returns_events_before_cursor() {
        let (_d, path) = log_with(1000);
        let mut src = ChatSource::new(path, Box::new(LineMapper));
        let first = src.window(300).unwrap();
        let older = src.older(&first.start, 300);
        assert_eq!(ids(&older.events)[0], "m400");
        assert_eq!(ids(&older.events)[299], "m699");
        assert!(older.has_older);
        let oldest = src.older(&src.older(&older.start, 300).start, 300);
        assert_eq!(ids(&oldest.events)[0], "m0");
        assert!(!oldest.has_older);
    }

    #[test]
    fn later_event_with_same_key_replaces_in_place() {
        struct Replacing;
        impl Mapper for Replacing {
            fn map_line(&mut self, line: &str) -> Vec<ChatEvent> {
                let (id, text) = line.split_once(':').unwrap();
                vec![ChatEvent::Message {
                    id: id.into(),
                    role: Role::Agent,
                    text: text.into(),
                }]
            }
        }
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("l");
        std::fs::write(&path, "a:one\nb:two\na:three\n").unwrap();
        let page = ChatSource::new(path, Box::new(Replacing))
            .window(10)
            .unwrap();
        let got: Vec<_> = page
            .events
            .iter()
            .map(|e| match e {
                ChatEvent::Message { id, text, .. } => (id.as_str(), text.as_str()),
                _ => unreachable!(),
            })
            .collect();
        assert_eq!(got, [("a", "three"), ("b", "two")]);
    }
}
