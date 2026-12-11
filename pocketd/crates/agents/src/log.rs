use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom};
use std::path::Path;

/// One complete line of a log and the byte offset where it starts.
#[derive(Debug, Clone, PartialEq)]
pub struct LogLine {
    pub text: String,
    pub start: u64,
}

/// The complete lines of `path` from byte `offset`, and the offset just after the last
/// one. A partial last line (the agent is mid-write) is left for the next read.
pub fn read_lines(path: &Path, offset: u64) -> io::Result<(Vec<LogLine>, u64)> {
    // An OpenCode mirror first takes in what its session's rows gained. A failed sync
    // leaves what was mirrored: the next read tries again.
    if crate::opencode::is_mirror(path) {
        if let Err(e) = crate::opencode::sync(path) {
            eprintln!("pocketd: syncing {} failed: {e}", path.display());
        }
    }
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
