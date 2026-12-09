//! What pocketd knows about coding agents: the phone wire types, how an hc terminal
//! becomes an agent, and (later) how session logs become chat events.

mod agent;
mod wire;

pub use agent::agent_from_terminal;
pub use wire::*;
