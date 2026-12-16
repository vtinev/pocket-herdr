//! Programs pocketd starts and must be able to stop: their output read with a cap, and
//! the whole process group ended on a timeout, not only the direct child.

use tokio::io::{AsyncRead, AsyncReadExt};
use tokio::process::Child;

/// Everything `r` gives, the first `cap` bytes kept. With `drain` the rest is read and
/// thrown away, so the writer never gets EPIPE for an output pocketd only clips; without
/// it reading stops at the cap (output past it is an error the caller handles).
pub async fn read_capped<R: AsyncRead + Unpin>(r: Option<R>, cap: usize, drain: bool) -> Vec<u8> {
    let Some(mut r) = r else { return Vec::new() };
    let mut buf = Vec::new();
    let mut chunk = [0u8; 8192];
    while let Ok(n) = r.read(&mut chunk).await {
        if n == 0 {
            break;
        }
        if buf.len() < cap {
            buf.extend_from_slice(&chunk[..n.min(cap - buf.len())]);
        }
        if buf.len() >= cap && !drain {
            break;
        }
    }
    buf
}

/// Ends the process group `child` leads (spawned with `process_group(0)`): the child and
/// everything it started that stayed in its group, such as a `sleep &` of a script. Only
/// while the child is not reaped (`id()` is `Some`): its pid is then still ours, so the
/// group is the one pocketd made.
pub fn kill_group(child: &Child) {
    if let Some(pid) = child.id().and_then(|p| i32::try_from(p).ok()) {
        // SAFETY: kill(2) takes no pointers; a negative pid names the process group.
        unsafe {
            libc::kill(-pid, libc::SIGKILL);
        }
    }
}
