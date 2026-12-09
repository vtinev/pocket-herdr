use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom};
use std::path::Path;

/// The complete lines of `path` from byte `offset`, and the offset just after the last
/// one. A partial last line (the agent is mid-write) is left for the next read.
pub fn read_from(path: &Path, offset: u64) -> io::Result<(Vec<String>, u64)> {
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
    let lines = bytes[..end]
        .split(|b| *b == b'\n')
        .map(|l| {
            String::from_utf8_lossy(l)
                .trim_end_matches('\r')
                .to_string()
        })
        .collect();
    Ok((lines, start + end as u64 + 1))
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
