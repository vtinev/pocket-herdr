//! Client for herdr-core (`hc`): socket discovery, JSON-RPC 2.0 over its Unix
//! socket, and the event subscription.

mod error;
mod path;
mod raw;
mod rpc;
pub mod types;
pub mod view;

pub use error::HcError;
pub use path::{socket_path, Env};
pub use raw::{key_bytes, type_bytes, type_bytes_or_untyped};
pub use rpc::{EventStream, Hc, HcEvent};
