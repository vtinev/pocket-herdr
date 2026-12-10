use std::fmt;
use std::path::PathBuf;

#[derive(Debug, Clone, PartialEq)]
pub enum HcError {
    /// The socket is missing or refuses connections: herdr-core is not running.
    NotRunning(PathBuf),
    /// herdr-core answered with a JSON-RPC error. `kind` is its stable `data.kind`.
    Api {
        code: i64,
        message: String,
        kind: Option<String>,
    },
    /// The connection closed before the answer came.
    Closed,
    Io(String),
    /// herdr-core sent something that is not the protocol.
    Protocol(String),
    /// herdr-core did not answer this method in time.
    Timeout(String),
    /// The session name is not a safe socket file name.
    InvalidSession(String),
}

impl HcError {
    /// Retrying cannot help.
    pub fn fatal(&self) -> bool {
        matches!(self, HcError::Protocol(_) | HcError::InvalidSession(_))
    }
}

impl fmt::Display for HcError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            HcError::NotRunning(p) => write!(
                f,
                "herdr-core is not running (no socket at {})",
                p.display()
            ),
            HcError::Api {
                code,
                message,
                kind,
            } => match kind {
                Some(k) => write!(f, "herdr-core error {code} {k}: {message}"),
                None => write!(f, "herdr-core error {code}: {message}"),
            },
            HcError::Closed => write!(f, "herdr-core closed the connection"),
            HcError::Io(e) => write!(f, "i/o error: {e}"),
            HcError::Protocol(e) => write!(f, "protocol error: {e}"),
            HcError::InvalidSession(s) => write!(f, "invalid session name {s:?}"),
            HcError::Timeout(m) => write!(f, "herdr-core did not answer {m} in time"),
        }
    }
}

impl std::error::Error for HcError {}
