//! Files on this machine for the phone: read with `std::fs`, never through a shell,
//! and capped so one huge file or folder cannot stall the link.

use crate::wire_io::{RpcError, INVALID_PARAMS};
use serde_json::{json, Value};
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};

pub const FS_ERROR: i64 = -32060;
/// Text returned at most; past it, `truncated`.
pub const MAX_TEXT: usize = 2 * 1024 * 1024;
/// Pictures are sent whole up to this size (hc's own put limit), else not at all.
pub const MAX_IMAGE: u64 = 8 * 1024 * 1024;
pub const MAX_ENTRIES: usize = 2000;

const IMAGE_EXTS: &[&str] = &["png", "jpg", "jpeg", "gif", "webp", "bmp"];

/// An absolute path, or `~` / `~/…` under `home`. Anything else is refused.
pub fn resolve(path: &str, home: &Path) -> Result<PathBuf, RpcError> {
    if path == "~" {
        return Ok(home.to_path_buf());
    }
    if let Some(rest) = path.strip_prefix("~/") {
        return Ok(home.join(rest));
    }
    if Path::new(path).is_absolute() {
        return Ok(PathBuf::from(path));
    }
    Err(RpcError::new(
        INVALID_PARAMS,
        "path: absolute, or starting with ~/",
    ))
}

pub fn fs_error(e: &std::io::Error, path: &Path) -> RpcError {
    let kind = match e.kind() {
        std::io::ErrorKind::NotFound => "not_found",
        std::io::ErrorKind::PermissionDenied => "denied",
        _ => "io",
    };
    RpcError::new(FS_ERROR, format!("{}: {e}", path.display())).with_data(json!({"kind": kind}))
}

/// Folders first, then by name (case ignored); dotfiles flagged `hidden`.
pub fn list(path: &Path) -> Result<Value, RpcError> {
    let read = fs::read_dir(path).map_err(|e| fs_error(&e, path))?;
    let mut entries: Vec<(bool, String, Value)> = Vec::new();
    let mut truncated = false;
    for entry in read.flatten() {
        if entries.len() == MAX_ENTRIES {
            truncated = true;
            break;
        }
        let name = entry.file_name().to_string_lossy().into_owned();
        let ft = entry.file_type().ok();
        let link = ft.is_some_and(|t| t.is_symlink());
        // A link counts as what it points to, so a linked folder opens like one.
        let meta = fs::metadata(entry.path()).ok();
        let dir = meta.as_ref().is_some_and(|m| m.is_dir());
        let kind = if dir {
            "dir"
        } else if link && meta.is_none() {
            "link"
        } else {
            "file"
        };
        let size = meta.filter(|m| m.is_file()).map(|m| m.len());
        entries.push((
            dir,
            name.to_lowercase(),
            json!({"name": name, "kind": kind, "size": size, "hidden": name.starts_with('.')}),
        ));
    }
    entries.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
    Ok(json!({
        "path": path,
        "entries": entries.into_iter().map(|e| e.2).collect::<Vec<_>>(),
        "truncated": truncated,
    }))
}

/// Text (cut at [`MAX_TEXT`]), a picture as base64, or a note that it is binary.
pub fn read(path: &Path) -> Result<Value, RpcError> {
    let meta = fs::metadata(path).map_err(|e| fs_error(&e, path))?;
    if meta.is_dir() {
        return Err(
            RpcError::new(FS_ERROR, format!("{} is a folder", path.display()))
                .with_data(json!({"kind": "is_dir"})),
        );
    }
    let size = meta.len();
    let image = path
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| IMAGE_EXTS.contains(&e.to_ascii_lowercase().as_str()));
    let mut file = fs::File::open(path).map_err(|e| fs_error(&e, path))?;
    if image && size <= MAX_IMAGE {
        let mut bytes = Vec::new();
        file.read_to_end(&mut bytes)
            .map_err(|e| fs_error(&e, path))?;
        return Ok(
            json!({"path": path, "size": size, "image": true, "binary": true,
            "truncated": false, "base64": base64(&bytes)}),
        );
    }
    let mut bytes = Vec::new();
    file.take(MAX_TEXT as u64)
        .read_to_end(&mut bytes)
        .map_err(|e| fs_error(&e, path))?;
    let truncated = size > bytes.len() as u64;
    let head = &bytes[..bytes.len().min(8192)];
    let text = if image || head.contains(&0) {
        None
    } else {
        match String::from_utf8(bytes) {
            Ok(t) => Some(t),
            // Cut mid-character at the cap: keep what is whole.
            Err(e) if truncated && e.utf8_error().error_len().is_none() => {
                let valid = e.utf8_error().valid_up_to();
                let mut b = e.into_bytes();
                b.truncate(valid);
                String::from_utf8(b).ok()
            }
            Err(_) => None,
        }
    };
    let mut out = json!({"path": path, "size": size, "image": image,
        "binary": text.is_none(), "truncated": truncated, "mtime": mtime(&meta)});
    if let Some(t) = text {
        out["text"] = Value::String(t);
    }
    Ok(out)
}

/// When a file last changed, in nanoseconds: with its size, the version a save expects.
fn mtime(meta: &fs::Metadata) -> u64 {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map_or(0, |d| d.as_nanos() as u64)
}

/// Saves the phone's edit of an existing text file, only if it is still the version
/// that was read (`size`, `mtime`): an agent's change since is never overwritten.
/// Written beside it and renamed over it, so it is whole or untouched; its mode stays;
/// through a link, the file it points to changes.
pub fn write(path: &Path, text: &str, size: u64, modified: u64) -> Result<Value, RpcError> {
    use std::io::Write;
    if text.len() > MAX_TEXT {
        return Err(RpcError::new(FS_ERROR, "Too long to save from the phone")
            .with_data(json!({"kind": "too_big"})));
    }
    let meta = fs::metadata(path).map_err(|e| fs_error(&e, path))?;
    if meta.is_dir() {
        return Err(
            RpcError::new(FS_ERROR, format!("{} is a folder", path.display()))
                .with_data(json!({"kind": "is_dir"})),
        );
    }
    if meta.len() != size || mtime(&meta) != modified {
        return Err(RpcError::new(
            FS_ERROR,
            format!(
                "{} changed on the machine since it was opened",
                path.display()
            ),
        )
        .with_data(json!({"kind": "changed"})));
    }
    let real = fs::canonicalize(path).map_err(|e| fs_error(&e, path))?;
    let (Some(dir), Some(name)) = (real.parent(), real.file_name()) else {
        return Err(RpcError::new(
            FS_ERROR,
            format!("{} cannot be saved", path.display()),
        ));
    };
    let tmp = dir.join(format!(
        ".{}.pocketdevdesk-{}",
        name.to_string_lossy(),
        std::process::id()
    ));
    let saved = (|| {
        let mut f = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&tmp)?;
        f.write_all(text.as_bytes())?;
        f.sync_all()?;
        fs::set_permissions(&tmp, meta.permissions())?;
        fs::rename(&tmp, &real)
    })();
    if let Err(e) = saved {
        let _ = fs::remove_file(&tmp);
        return Err(fs_error(&e, path));
    }
    let now = fs::metadata(&real).map_err(|e| fs_error(&e, path))?;
    Ok(json!({"path": path, "size": now.len(), "mtime": mtime(&now)}))
}

/// One download piece.
pub const CHUNK: u64 = 1024 * 1024;

/// A piece of any file from `offset`, for saving it on the phone: `{data, size, eof}`.
pub fn chunk(path: &Path, offset: u64) -> Result<Value, RpcError> {
    use std::io::{Seek, SeekFrom};
    let meta = fs::metadata(path).map_err(|e| fs_error(&e, path))?;
    if meta.is_dir() {
        return Err(
            RpcError::new(FS_ERROR, format!("{} is a folder", path.display()))
                .with_data(json!({"kind": "is_dir"})),
        );
    }
    let size = meta.len();
    let mut file = fs::File::open(path).map_err(|e| fs_error(&e, path))?;
    file.seek(SeekFrom::Start(offset.min(size)))
        .map_err(|e| fs_error(&e, path))?;
    let mut buf = Vec::with_capacity(CHUNK.min(size.saturating_sub(offset)) as usize);
    file.take(CHUNK)
        .read_to_end(&mut buf)
        .map_err(|e| fs_error(&e, path))?;
    let end = offset + buf.len() as u64;
    Ok(json!({"data": base64(&buf), "size": size, "eof": buf.is_empty() || end >= size}))
}

pub fn base64(bytes: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let n = (u32::from(chunk[0]) << 16)
            | (u32::from(*chunk.get(1).unwrap_or(&0)) << 8)
            | u32::from(*chunk.get(2).unwrap_or(&0));
        for i in 0..4 {
            if i <= chunk.len() {
                out.push(T[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_matches_the_standard_alphabet_with_padding() {
        assert_eq!(base64(b""), "");
        assert_eq!(base64(b"f"), "Zg==");
        assert_eq!(base64(b"fo"), "Zm8=");
        assert_eq!(base64(b"foo"), "Zm9v");
        assert_eq!(base64(b"foobar"), "Zm9vYmFy");
    }
}
