//! `pocketd supervisor`: a long-lived, user-private process that owns standalone sessions,
//! so a child outlives the SSH connection that launched it.
//!
//! Step 1 of the standalone plan: lifetime only. Children get a real PTY (libc), output is
//! kept as plain bytes in a bounded ring and drawn on a screen of its own (`vt100`).
//!
//! Wire: a local Unix socket in a private runtime directory, same-UID peers only, frames of
//! a 4-byte big-endian length then one JSON object. The first frame must be `hello` with
//! [`VERSION`]. No TCP.

pub mod client;

use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::fs::{DirBuilder, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant};

/// The protocol version `hello` must name.
pub const VERSION: u32 = 1;
/// The largest request frame accepted; a bigger one closes the connection.
pub(crate) const MAX_REQUEST: usize = 64 * 1024;
/// Output kept per session, oldest bytes dropped first.
const RING: usize = 64 * 1024;
/// Bytes one `write` may carry.
pub(crate) const MAX_WRITE: usize = 4096;
/// Sessions (running or exited) kept at once.
const MAX_SESSIONS: usize = 32;
/// Lost sessions remembered from earlier generations.
const MAX_LOST: usize = 64;
/// Clients connected at once.
const MAX_CLIENTS: usize = 16;
/// How long `stop` waits after SIGTERM, then after SIGKILL.
const STOP_GRACE: Duration = Duration::from_secs(5);
/// Rows of history kept above each screen, in memory only.
const SCROLLBACK: usize = 1000;
/// Fixed PTY size, announced to the phone with each screen.
const COLS: u16 = 80;
const ROWS: u16 = 24;

/// `pocketd supervisor [--runtime-dir DIR] [--detach]`; the process exit code.
pub fn run(runtime_dir: Option<PathBuf>, detach: bool) -> i32 {
    let named = runtime_dir.is_some();
    let dir = match runtime_dir.map(Ok).unwrap_or_else(self::runtime_dir) {
        Ok(d) => d,
        Err(e) => return fail(&e, 2),
    };
    // The default's parent (`~/.local/state`) may not exist yet; a named one must.
    if !named {
        if let Some(parent) = dir.parent() {
            if let Err(e) = std::fs::create_dir_all(parent) {
                return fail(&format!("{}: {e}", parent.display()), 2);
            }
        }
    }
    if let Err(e) = prepare_dir(&dir) {
        return fail(&e, 2);
    }
    if detach {
        return spawn_detached(&dir);
    }
    match serve(&dir) {
        Ok(()) => 0,
        Err((msg, code)) => fail(&msg, code),
    }
}

fn fail(msg: &str, code: i32) -> i32 {
    eprintln!("pocketd supervisor: {msg}");
    code
}

/// The runtime directory when none is named: `POCKET_SUPERVISOR_DIR` (tests), else
/// [`default_dir`]. `serve` finds the supervisor there too. Only says where: creates nothing.
pub(crate) fn runtime_dir() -> Result<PathBuf, String> {
    match std::env::var_os("POCKET_SUPERVISOR_DIR") {
        Some(d) => Ok(PathBuf::from(d)),
        None => default_dir(),
    }
}

/// `$XDG_STATE_HOME/pocketdevdesk`, else `~/.local/state/pocketdevdesk`.
fn default_dir() -> Result<PathBuf, String> {
    dir_for(
        std::env::var_os("XDG_STATE_HOME").map(PathBuf::from),
        std::env::var_os("HOME").map(PathBuf::from),
    )
}

/// Never `$XDG_RUNTIME_DIR`: logind removes it at the last logout of a user who does not
/// linger, socket and lock with it, while the supervisor and its sessions live on. The
/// next start would then be a second supervisor, the first one's sessions out of reach.
fn dir_for(state_home: Option<PathBuf>, home: Option<PathBuf>) -> Result<PathBuf, String> {
    if let Some(s) = state_home.filter(|s| s.is_absolute()) {
        return Ok(s.join("pocketdevdesk"));
    }
    let home = home
        .filter(|h| h.is_absolute())
        .ok_or("no absolute XDG_STATE_HOME or HOME for the runtime directory")?;
    Ok(home.join(".local/state/pocketdevdesk"))
}

/// Creates `dir` 0700 if missing; refuses one that is not a real directory, not ours, or
/// open to group or others. Never changes an existing directory's mode.
fn prepare_dir(dir: &Path) -> Result<(), String> {
    if !dir.is_absolute() {
        return Err(format!(
            "runtime directory {} is not absolute",
            dir.display()
        ));
    }
    match DirBuilder::new().mode(0o700).create(dir) {
        Ok(()) => {}
        Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
        Err(e) => return Err(format!("runtime directory {}: {e}", dir.display())),
    }
    let md = std::fs::symlink_metadata(dir)
        .map_err(|e| format!("runtime directory {}: {e}", dir.display()))?;
    if !md.is_dir() {
        return Err(format!(
            "runtime directory {} is not a directory",
            dir.display()
        ));
    }
    // SAFETY: geteuid has no preconditions.
    let me = unsafe { libc::geteuid() };
    if md.uid() != me {
        return Err(format!(
            "runtime directory {} belongs to uid {}, not {me}",
            dir.display(),
            md.uid()
        ));
    }
    let mode = md.permissions().mode() & 0o777;
    if mode & 0o077 != 0 {
        return Err(format!(
            "runtime directory {} is not private (mode {mode:04o}); it must be 0700",
            dir.display()
        ));
    }
    Ok(())
}

pub(crate) fn socket_path(dir: &Path) -> PathBuf {
    dir.join("supervisor.sock")
}

/// Starts this binary again as a supervisor in its own session, stdio away from the caller,
/// waits for it to answer `hello`, prints `{"pid","socket","generation"}`.
fn spawn_detached(dir: &Path) -> i32 {
    let exe = match std::env::current_exe() {
        Ok(e) => e,
        Err(e) => return fail(&format!("own path: {e}"), 1),
    };
    let log = match OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(dir.join("supervisor.log"))
    {
        Ok(f) => f,
        Err(e) => return fail(&format!("log: {e}"), 1),
    };
    let mut cmd = Command::new(exe);
    cmd.arg("supervisor")
        .arg("--runtime-dir")
        .arg(dir)
        .current_dir("/")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::from(log));
    // SAFETY: only async-signal-safe calls between fork and exec.
    unsafe {
        cmd.pre_exec(|| {
            if libc::setsid() < 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(())
        });
    }
    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(e) => return fail(&format!("start: {e}"), 1),
    };
    let sock = socket_path(dir);
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        if let Ok(Some(status)) = child.try_wait() {
            return fail(
                &format!(
                    "the supervisor stopped at once ({status}); see {}",
                    dir.join("supervisor.log").display()
                ),
                1,
            );
        }
        if let Ok(hello) = probe(&sock) {
            if hello["pid"].as_u64() == Some(u64::from(child.id())) {
                println!(
                    "{}",
                    json!({"pid": child.id(), "socket": sock, "generation": hello["generation"]})
                );
                return 0;
            }
        }
        if Instant::now() > deadline {
            return fail("the supervisor did not answer in time", 1);
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

/// Connects and says hello; the reply.
fn probe(sock: &Path) -> io::Result<Value> {
    let mut s = UnixStream::connect(sock)?;
    s.set_read_timeout(Some(Duration::from_secs(2)))?;
    write_frame(&mut s, &json!({"op": "hello", "version": VERSION}))?;
    let mut len = [0u8; 4];
    s.read_exact(&mut len)?;
    let mut body = vec![0u8; u32::from_be_bytes(len) as usize];
    s.read_exact(&mut body)?;
    serde_json::from_slice(&body).map_err(io::Error::other)
}

// ---- state ----

#[derive(Clone, Copy)]
struct Exit {
    code: Option<i32>,
    signal: Option<i32>,
}

impl Exit {
    fn json(self) -> Value {
        json!({"code": self.code, "signal": self.signal})
    }
}

struct Session {
    id: String,
    label: String,
    argv: Vec<String>,
    cwd: String,
    pid: u32,
    /// Unreaped while `exit` is None: only the waiter reaps, under the lock, so a signal sent
    /// under the lock always reaches our own child.
    child: Option<Child>,
    master: Arc<File>,
    ring: VecDeque<u8>,
    /// The output drawn as a terminal shows it.
    screen: vt100::Parser,
    /// Bytes ever read from the PTY.
    total: u64,
    exit: Option<Exit>,
}

#[derive(Clone, serde::Serialize, Deserialize)]
struct Lost {
    id: String,
    generation: u64,
    label: String,
    /// Where it ran, so the phone can still say which one it was; empty from a
    /// supervisor before it was kept.
    #[serde(default)]
    cwd: String,
}

#[derive(Default, serde::Serialize, Deserialize)]
struct Persisted {
    generation: u64,
    /// Sessions running when this was written.
    #[serde(default)]
    running: Vec<Lost>,
    /// Sessions earlier generations lost.
    #[serde(default)]
    lost: Vec<Lost>,
}

struct State {
    sessions: Vec<Session>,
    next: u64,
    lost: Vec<Lost>,
    clients: usize,
    /// Launches by their request id, this generation only: `None` while one is starting,
    /// then its reply, so a retry after a lost reply gets the same session.
    requests: VecDeque<(String, Option<Value>)>,
}

/// How many launch request ids are remembered.
const REQUESTS: usize = 256;

struct Shared {
    generation: u64,
    dir: PathBuf,
    state: Mutex<State>,
    changed: Condvar,
}

impl Shared {
    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Records the running sessions, so a successor can report them lost.
    fn persist(&self, st: &State) {
        let p = Persisted {
            generation: self.generation,
            running: st
                .sessions
                .iter()
                .filter(|s| s.exit.is_none())
                .map(|s| Lost {
                    id: s.id.clone(),
                    generation: self.generation,
                    label: s.label.clone(),
                    cwd: s.cwd.clone(),
                })
                .collect(),
            lost: st.lost.clone(),
        };
        if let Err(e) = write_state(&self.dir, &p) {
            eprintln!("pocketd supervisor: state: {e}");
        }
    }
}

fn write_state(dir: &Path, p: &Persisted) -> io::Result<()> {
    let mut tmp = tempfile::NamedTempFile::new_in(dir)?;
    tmp.write_all(
        serde_json::to_string(p)
            .map_err(io::Error::other)?
            .as_bytes(),
    )?;
    tmp.persist(dir.join("state.json")).map_err(|e| e.error)?;
    Ok(())
}

// ---- serve ----

fn serve(dir: &Path) -> Result<(), (String, i32)> {
    let lock = OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .mode(0o600)
        .open(dir.join("supervisor.lock"))
        .map_err(|e| (format!("lock: {e}"), 1))?;
    // SAFETY: a valid descriptor we own.
    if unsafe { libc::flock(lock.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        return Err((
            format!("already running for {} (lock held)", dir.display()),
            3,
        ));
    }
    // A supervisor without a terminal never gets SIGHUP; one started in a shell ignores it.
    // SAFETY: setting a disposition has no preconditions.
    unsafe { libc::signal(libc::SIGHUP, libc::SIG_IGN) };

    let prev: Persisted = std::fs::read(dir.join("state.json"))
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default();
    let generation = prev.generation + 1;
    // Whatever the predecessor still ran is lost: never adopted, by PID or otherwise.
    let mut lost = prev.lost;
    lost.extend(prev.running);
    let excess = lost.len().saturating_sub(MAX_LOST);
    lost.drain(..excess);

    let shared = Arc::new(Shared {
        generation,
        dir: dir.to_path_buf(),
        state: Mutex::new(State {
            sessions: Vec::new(),
            next: 1,
            lost,
            clients: 0,
            requests: VecDeque::new(),
        }),
        changed: Condvar::new(),
    });
    shared.persist(&shared.lock());

    let sock = socket_path(dir);
    if sock.as_os_str().len() > 100 {
        return Err((format!("socket path too long: {}", sock.display()), 2));
    }
    // We hold the lock, so a socket file here is a dead predecessor's.
    let _ = std::fs::remove_file(&sock);
    let listener = UnixListener::bind(&sock).map_err(|e| (format!("bind: {e}"), 1))?;
    let _ = std::fs::set_permissions(&sock, std::fs::Permissions::from_mode(0o600));
    println!(
        "{}",
        json!({"ready": true, "pid": std::process::id(), "generation": generation, "socket": sock})
    );
    let _ = io::stdout().flush();

    // SAFETY: geteuid has no preconditions.
    let me = unsafe { libc::geteuid() };
    for conn in listener.incoming() {
        let Ok(mut conn) = conn else { continue };
        if peer_uid(&conn).ok() != Some(me) {
            continue; // dropped unanswered
        }
        {
            let mut st = shared.lock();
            if st.clients >= MAX_CLIENTS {
                drop(st);
                let _ = write_frame(&mut conn, &err("too many clients"));
                continue;
            }
            st.clients += 1;
        }
        let shared = shared.clone();
        std::thread::spawn(move || {
            client(&shared, conn);
            shared.lock().clients -= 1;
        });
    }
    drop(lock);
    Ok(())
}

fn peer_uid(s: &UnixStream) -> io::Result<u32> {
    // SAFETY: ucred is plain data; getsockopt writes at most `len` bytes into it.
    unsafe {
        let mut cred: libc::ucred = std::mem::zeroed();
        let mut len = std::mem::size_of::<libc::ucred>() as libc::socklen_t;
        if libc::getsockopt(
            s.as_raw_fd(),
            libc::SOL_SOCKET,
            libc::SO_PEERCRED,
            (&mut cred as *mut libc::ucred).cast(),
            &mut len,
        ) != 0
        {
            return Err(io::Error::last_os_error());
        }
        Ok(cred.uid)
    }
}

fn err(msg: &str) -> Value {
    json!({"ok": false, "error": msg})
}

fn write_frame(w: &mut impl Write, v: &Value) -> io::Result<()> {
    let body = serde_json::to_vec(v).map_err(io::Error::other)?;
    let len = u32::try_from(body.len()).map_err(io::Error::other)?;
    w.write_all(&len.to_be_bytes())?;
    w.write_all(&body)?;
    w.flush()
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "lowercase")]
enum Request {
    Hello {
        version: u32,
    },
    Launch {
        argv: Vec<String>,
        cwd: String,
        label: String,
        #[serde(default)]
        request: Option<String>,
    },
    List,
    Read {
        id: String,
        #[serde(default)]
        since: u64,
    },
    Write {
        id: String,
        bytes: Vec<u8>,
    },
    Stop {
        id: String,
    },
    Screen {
        id: String,
    },
}

/// One connection: frames until EOF, an oversized frame, a wrong version or a write error.
/// Nothing here touches another client's sessions beyond the request it names.
fn client(shared: &Arc<Shared>, mut conn: UnixStream) {
    let mut greeted = false;
    loop {
        let mut len = [0u8; 4];
        if conn.read_exact(&mut len).is_err() {
            return;
        }
        let len = u32::from_be_bytes(len) as usize;
        if len > MAX_REQUEST {
            let _ = write_frame(&mut conn, &err("frame too large"));
            return;
        }
        let mut body = vec![0u8; len];
        if conn.read_exact(&mut body).is_err() {
            return;
        }
        let (reply, close) = match serde_json::from_slice::<Request>(&body) {
            Err(e) => (err(&format!("bad request: {e}")), false),
            Ok(Request::Hello { version }) if version == VERSION => {
                greeted = true;
                (
                    json!({"ok": true, "version": VERSION, "generation": shared.generation,
                           "pid": std::process::id()}),
                    false,
                )
            }
            Ok(Request::Hello { version }) => (
                json!({"ok": false, "error": format!("unsupported version {version}"),
                       "supported": VERSION, "pid": std::process::id()}),
                true,
            ),
            Ok(_) if !greeted => (err("hello first"), true),
            Ok(req) => (handle(shared, req), false),
        };
        if write_frame(&mut conn, &reply).is_err() || close {
            return;
        }
    }
}

fn handle(shared: &Arc<Shared>, req: Request) -> Value {
    match req {
        Request::Hello { .. } => unreachable!("handled by client"),
        Request::Launch {
            argv,
            cwd,
            label,
            request,
        } => {
            if let Some(r) = &request {
                if r.is_empty()
                    || r.len() > 64
                    || !r.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
                {
                    return err("request: 1-64 of letters, digits and -");
                }
                let mut st = shared.lock();
                match st.requests.iter().find(|(k, _)| k == r) {
                    Some((_, Some(reply))) => return reply.clone(),
                    Some((_, None)) => return err("that launch is still starting"),
                    None => {
                        if st.requests.len() >= REQUESTS {
                            st.requests.pop_front();
                        }
                        st.requests.push_back((r.clone(), None));
                    }
                }
            }
            let reply = launch(shared, argv, cwd, label).unwrap_or_else(|e| err(&e));
            if let Some(r) = request {
                let mut st = shared.lock();
                if let Some(i) = st.requests.iter().position(|(k, _)| *k == r) {
                    // A failed launch started nothing: its retry may try again.
                    if reply["ok"] == true {
                        st.requests[i].1 = Some(reply.clone());
                    } else {
                        st.requests.remove(i);
                    }
                }
            }
            reply
        }
        Request::List => {
            let st = shared.lock();
            let sessions: Vec<Value> = st
                .sessions
                .iter()
                .map(|s| {
                    json!({"id": s.id, "generation": shared.generation, "label": s.label,
                           "argv": s.argv, "cwd": s.cwd, "pid": s.pid,
                           "state": if s.exit.is_some() { "exited" } else { "running" },
                           "exit": s.exit.map(Exit::json)})
                })
                .collect();
            let lost: Vec<Value> = st
                .lost
                .iter()
                .map(|l| {
                    json!({"id": l.id, "generation": l.generation, "label": l.label,
                           "cwd": l.cwd, "state": "lost"})
                })
                .collect();
            json!({"ok": true, "generation": shared.generation, "sessions": sessions,
                   "lost": lost})
        }
        Request::Read { id, since } => {
            let st = shared.lock();
            let Some(s) = find(&st, &id) else {
                return missing(&st, &id);
            };
            let start = s.total - s.ring.len() as u64;
            let from = since.clamp(start, s.total);
            let bytes: Vec<u8> = s
                .ring
                .iter()
                .skip((from - start) as usize)
                .copied()
                .collect();
            json!({"ok": true, "id": s.id, "start": from, "end": s.total, "bytes": bytes,
                   "exit": s.exit.map(Exit::json)})
        }
        Request::Write { id, bytes } => {
            if bytes.len() > MAX_WRITE {
                return err("write too large");
            }
            let master = {
                let st = shared.lock();
                let Some(s) = find(&st, &id) else {
                    return missing(&st, &id);
                };
                if s.exit.is_some() {
                    return err("exited");
                }
                s.master.clone()
            };
            // Outside the lock: a child that does not read must not stall everyone else.
            match (&*master).write_all(&bytes) {
                Ok(()) => json!({"ok": true, "written": bytes.len()}),
                Err(e) => err(&format!("write: {e}")),
            }
        }
        Request::Stop { id } => stop(shared, &id),
        Request::Screen { id } => {
            let st = shared.lock();
            let Some(s) = find(&st, &id) else {
                return missing(&st, &id);
            };
            let screen = s.screen.screen();
            let (rows, cols) = screen.size();
            let (y, x) = screen.cursor_position();
            let formatted: Vec<String> = screen.rows_formatted(0, cols.get()).collect();
            // shortcut: the visible screen only, no history; add it when a reader needs rows
            // that scrolled off (prompts and status lines are on screen).
            json!({"ok": true, "id": s.id, "text": screen.contents(), "formatted": formatted,
                   "cols": cols, "rows": rows, "x": x, "y": y, "exit": s.exit.map(Exit::json)})
        }
    }
}

fn find<'a>(st: &'a State, id: &str) -> Option<&'a Session> {
    st.sessions.iter().find(|s| s.id == id)
}

fn missing(st: &State, id: &str) -> Value {
    if st.lost.iter().any(|l| l.id == id) {
        err("lost: its supervisor stopped; this one does not own it")
    } else {
        err("no such session")
    }
}

fn valid_label(l: &str) -> bool {
    !l.is_empty()
        && l.len() <= 64
        && l.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.' | ' '))
}

fn launch(
    shared: &Arc<Shared>,
    argv: Vec<String>,
    cwd: String,
    label: String,
) -> Result<Value, String> {
    if argv.is_empty() || argv.len() > 256 {
        return Err("argv must have 1 to 256 entries".into());
    }
    if argv[0].is_empty() || argv.iter().any(|a| a.len() > 4096 || a.contains('\0')) {
        return Err("bad argv entry".into());
    }
    if !valid_label(&label) {
        return Err("label: 1-64 of letters, digits, space, - _ .".into());
    }
    let cwd_path = Path::new(&cwd);
    if !cwd_path.is_absolute() || cwd.contains('\0') || !cwd_path.is_dir() {
        return Err("cwd must be an existing absolute directory".into());
    }
    {
        let mut st = shared.lock();
        if st.sessions.len() >= MAX_SESSIONS {
            // Make room by forgetting the oldest exited session, never a running one.
            match st.sessions.iter().position(|s| s.exit.is_some()) {
                Some(i) => {
                    st.sessions.remove(i);
                }
                None => return Err("too many sessions".into()),
            }
        }
    }

    let (master, slave) = open_pty().map_err(|e| format!("pty: {e}"))?;
    let mut cmd = Command::new(&argv[0]);
    cmd.args(&argv[1..]).current_dir(cwd_path);
    let stdio = |fd: &OwnedFd| fd.try_clone().map(Stdio::from);
    cmd.stdin(stdio(&slave).map_err(|e| e.to_string())?)
        .stdout(stdio(&slave).map_err(|e| e.to_string())?)
        .stderr(stdio(&slave).map_err(|e| e.to_string())?);
    // SAFETY: only async-signal-safe calls between fork and exec.
    unsafe {
        cmd.pre_exec(|| {
            if libc::setsid() < 0 {
                return Err(io::Error::last_os_error());
            }
            // Stdin is the PTY slave: make it this session's controlling terminal.
            if libc::ioctl(0, libc::TIOCSCTTY, 0) < 0 {
                return Err(io::Error::last_os_error());
            }
            libc::signal(libc::SIGHUP, libc::SIG_DFL);
            Ok(())
        });
    }
    let child = cmd.spawn().map_err(|e| format!("spawn {}: {e}", argv[0]))?;
    drop(cmd); // the slave copies it held
    drop(slave);
    let pid = child.id();
    let master = Arc::new(File::from(master));
    let reader = master.try_clone().map_err(|e| e.to_string())?;

    let id = {
        let mut st = shared.lock();
        let id = format!("g{}-{}", shared.generation, st.next);
        st.next += 1;
        st.sessions.push(Session {
            id: id.clone(),
            label: label.clone(),
            argv,
            cwd,
            pid,
            child: Some(child),
            master,
            ring: VecDeque::new(),
            screen: vt100::Parser::new(
                ROWS.try_into().expect("rows"),
                COLS.try_into().expect("cols"),
                SCROLLBACK,
            ),
            total: 0,
            exit: None,
        });
        shared.persist(&st);
        id
    };
    {
        let (shared, id) = (shared.clone(), id.clone());
        std::thread::spawn(move || drain(&shared, &id, reader));
    }
    {
        let (shared, id) = (shared.clone(), id.clone());
        std::thread::spawn(move || reap(&shared, &id, pid));
    }
    Ok(json!({"ok": true, "id": id, "generation": shared.generation, "pid": pid, "label": label}))
}

/// Reads the PTY until the child side closes, viewers or not, into the bounded ring.
fn drain(shared: &Shared, id: &str, mut pty: File) {
    let mut buf = [0u8; 4096];
    loop {
        match pty.read(&mut buf) {
            Ok(0) => return,
            Ok(n) => {
                let mut st = shared.lock();
                let Some(s) = st.sessions.iter_mut().find(|s| s.id == id) else {
                    return;
                };
                s.ring.extend(&buf[..n]);
                s.screen.process(&buf[..n]);
                let excess = s.ring.len().saturating_sub(RING);
                s.ring.drain(..excess);
                s.total += n as u64;
                drop(st);
                shared.changed.notify_all();
            }
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(_) => return, // EIO once every slave copy is closed
        }
    }
}

/// Waits for the child without reaping it, then reaps it under the lock.
fn reap(shared: &Shared, id: &str, pid: u32) {
    loop {
        // SAFETY: siginfo_t is plain data; waitid fills it.
        let r = unsafe {
            let mut info: libc::siginfo_t = std::mem::zeroed();
            libc::waitid(
                libc::P_PID,
                pid as libc::id_t,
                &mut info,
                libc::WEXITED | libc::WNOWAIT,
            )
        };
        if r == 0 || io::Error::last_os_error().kind() != io::ErrorKind::Interrupted {
            break;
        }
    }
    let mut st = shared.lock();
    if let Some(s) = st.sessions.iter_mut().find(|s| s.id == id) {
        if let Some(mut child) = s.child.take() {
            let status = child.wait();
            s.exit = Some(match status {
                Ok(st) => Exit {
                    code: st.code(),
                    signal: st.signal(),
                },
                Err(_) => Exit {
                    code: None,
                    signal: None,
                },
            });
        }
    }
    shared.persist(&st);
    drop(st);
    shared.changed.notify_all();
}

/// SIGTERM to this session's own child only, SIGKILL after a grace; reports the exit.
fn stop(shared: &Shared, id: &str) -> Value {
    let mut st = shared.lock();
    for sig in [libc::SIGTERM, libc::SIGKILL] {
        let Some(s) = st.sessions.iter().find(|s| s.id == id) else {
            return missing(&st, id);
        };
        if let Some(exit) = s.exit {
            return json!({"ok": true, "id": id, "exit": exit.json()});
        }
        // Unreaped (exit is None and only `reap` reaps, under this lock): still our child.
        // SAFETY: kill has no memory preconditions.
        unsafe { libc::kill(s.pid as libc::pid_t, sig) };
        let deadline = Instant::now() + STOP_GRACE;
        loop {
            let done = find(&st, id).is_none_or(|s| s.exit.is_some());
            let left = deadline.saturating_duration_since(Instant::now());
            if done || left.is_zero() {
                break;
            }
            st = shared
                .changed
                .wait_timeout(st, left)
                .unwrap_or_else(|e| e.into_inner())
                .0;
        }
    }
    match find(&st, id).and_then(|s| s.exit) {
        Some(exit) => json!({"ok": true, "id": id, "exit": exit.json()}),
        None => err("did not exit after SIGKILL"),
    }
}

/// A PTY pair at the fixed size; neither end becomes our controlling terminal.
fn open_pty() -> io::Result<(OwnedFd, OwnedFd)> {
    // SAFETY: plain libc calls on descriptors we own; each result is checked.
    unsafe {
        let m = libc::posix_openpt(libc::O_RDWR | libc::O_NOCTTY | libc::O_CLOEXEC);
        if m < 0 {
            return Err(io::Error::last_os_error());
        }
        let master = OwnedFd::from_raw_fd(m);
        if libc::grantpt(m) != 0 || libc::unlockpt(m) != 0 {
            return Err(io::Error::last_os_error());
        }
        let mut name = [0 as libc::c_char; 128];
        let r = libc::ptsname_r(m, name.as_mut_ptr(), name.len());
        if r != 0 {
            return Err(io::Error::from_raw_os_error(r));
        }
        let s = libc::open(
            name.as_ptr(),
            libc::O_RDWR | libc::O_NOCTTY | libc::O_CLOEXEC,
        );
        if s < 0 {
            return Err(io::Error::last_os_error());
        }
        let slave = OwnedFd::from_raw_fd(s);
        let size = libc::winsize {
            ws_row: ROWS,
            ws_col: COLS,
            ws_xpixel: 0,
            ws_ypixel: 0,
        };
        if libc::ioctl(m, libc::TIOCSWINSZ, &size) != 0 {
            return Err(io::Error::last_os_error());
        }
        Ok((master, slave))
    }
}

#[cfg(test)]
mod tests {

    #[test]
    fn the_runtime_directory_outlives_a_logout() {
        let p = |s: &str| Some(PathBuf::from(s));
        assert_eq!(
            dir_for(p("/s"), p("/h")),
            Ok(PathBuf::from("/s/pocketdevdesk"))
        );
        assert_eq!(
            dir_for(p("relative"), p("/h")),
            Ok(PathBuf::from("/h/.local/state/pocketdevdesk"))
        );
        assert_eq!(
            dir_for(None, p("/h")),
            Ok(PathBuf::from("/h/.local/state/pocketdevdesk"))
        );
        assert!(dir_for(None, None).is_err());
        assert!(dir_for(None, p("h")).is_err());
    }

    use super::*;

    #[test]
    fn labels_are_plain_words() {
        assert!(valid_label("scratch-1 test_a.b"));
        for bad in ["", "a;b", "a\nb", "$(x)", &"x".repeat(65)] {
            assert!(!valid_label(bad), "{bad:?}");
        }
    }

    #[test]
    fn a_shared_runtime_dir_is_refused() {
        let d = tempfile::tempdir().unwrap();
        std::fs::set_permissions(d.path(), std::fs::Permissions::from_mode(0o755)).unwrap();
        assert!(prepare_dir(d.path()).unwrap_err().contains("0755"));
        std::fs::set_permissions(d.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
        assert!(prepare_dir(d.path()).is_ok());
    }
}
