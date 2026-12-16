use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom};
use std::path::Path;

/// An OpenCode mirror first takes in what its session's rows gained. A failed sync
/// leaves what was mirrored: the next read tries again.
fn sync_mirror(path: &Path) {
    if crate::opencode::is_mirror(path) {
        if let Err(e) = crate::opencode::sync(path) {
            eprintln!("pocketd: syncing {} failed: {e}", path.display());
        }
    }
}

/// One complete line of a log and the byte offset where it starts.
#[derive(Debug, Clone, PartialEq)]
pub struct LogLine {
    pub text: String,
    pub start: u64,
}

/// The complete lines of `path` from byte `offset`, and the offset just after the last
/// one. A partial last line (the agent is mid-write) is left for the next read.
pub fn read_lines(path: &Path, offset: u64) -> io::Result<(Vec<LogLine>, u64)> {
    sync_mirror(path);
    let mut file = File::open(path)?;
    let len = file.metadata()?.len();
    // A log shorter than the cursor was replaced: read it from the start.
    let start = if offset > len { 0 } else { offset };
    file.seek(SeekFrom::Start(start))?;
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes)?;
    let Some(end) = bytes.iter().rposition(|b| *b == b'\n') else {
        return Ok((Vec::new(), start));
    };
    let mut lines = Vec::new();
    let mut at = 0usize;
    for raw in bytes[..end].split(|b| *b == b'\n') {
        lines.push(LogLine {
            text: String::from_utf8_lossy(raw)
                .trim_end_matches('\r')
                .to_string(),
            start: start + at as u64,
        });
        at += raw.len() + 1;
    }
    Ok((lines, start + end as u64 + 1))
}

/// Where the last `max_bytes` of `path` begin, moved on to the start of a whole line: a
/// line cut by the limit is left out. 0 for a log no longer than that.
pub fn tail_start(path: &Path, max_bytes: u64) -> io::Result<u64> {
    sync_mirror(path);
    let mut file = File::open(path)?;
    let len = file.metadata()?.len();
    if len <= max_bytes {
        return Ok(0);
    }
    // From the byte before the window: a newline there means the window starts a line.
    let mut at = len - max_bytes - 1;
    file.seek(SeekFrom::Start(at))?;
    let mut chunk = [0u8; 8192];
    loop {
        let n = file.read(&mut chunk)?;
        if n == 0 {
            return Ok(len);
        }
        if let Some(i) = chunk[..n].iter().position(|b| *b == b'\n') {
            return Ok(at + i as u64 + 1);
        }
        at += n as u64;
    }
}

/// Like [`read_lines`], without the offsets.
pub fn read_from(path: &Path, offset: u64) -> io::Result<(Vec<String>, u64)> {
    let (lines, end) = read_lines(path, offset)?;
    Ok((lines.into_iter().map(|l| l.text).collect(), end))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn the_tail_starts_at_a_whole_line() {
        let dir = tempfile::tempdir().unwrap();
        let p = dir.path().join("big.jsonl");
        let mut f = std::fs::File::create(&p).unwrap();
        // A long first line, then many short ones: the window cuts into the long one.
        f.write_all(&vec![b'x'; 3_000_000]).unwrap();
        f.write_all(b"\n").unwrap();
        for i in 0..50_000 {
            writeln!(f, "line {i}").unwrap();
        }
        let len = f.metadata().unwrap().len();
        let start = tail_start(&p, 100_000).unwrap();
        assert!(start >= len - 100_000, "{start}");
        let (lines, end) = read_from(&p, start).unwrap();
        assert_eq!(end, len);
        assert!(lines[0].starts_with("line "), "{}", lines[0]);
        assert_eq!(lines.last().unwrap(), "line 49999");
        // Whole lines only: the first is the one after the cut.
        let n: usize = lines[0]["line ".len()..].parse().unwrap();
        assert_eq!(lines.len(), 50_000 - n);
        // The window starting on a line boundary keeps that line.
        let exact = len - "line 49999\n".len() as u64;
        assert_eq!(tail_start(&p, len - exact).unwrap(), exact);
        // Small logs are read whole.
        assert_eq!(tail_start(&p, len).unwrap(), 0);
    }

    #[test]
    fn partial_last_line_not_consumed() {
        let dir = tempfile::tempdir().unwrap();
        let p = dir.path().join("a.jsonl");
        let mut f = std::fs::File::create(&p).unwrap();
        f.write_all(b"one\ntwo\nthr").unwrap();
        let (lines, off) = read_from(&p, 0).unwrap();
        assert_eq!(lines, ["one", "two"]);
        assert_eq!(off, 8);
        f.write_all(b"ee\nfour\n").unwrap();
        let (lines, off) = read_from(&p, off).unwrap();
        assert_eq!(lines, ["three", "four"]);
        assert_eq!(off, 19);
        let (lines, off2) = read_from(&p, off).unwrap();
        assert!(lines.is_empty());
        assert_eq!(off2, off);
    }
}
