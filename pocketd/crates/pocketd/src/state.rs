//! The agent table: what hc says, turned into agents, with only real changes reported.

use agents::proc::Proc;
use agents::{agent_from_terminal, run_id, Agent, Ask, CAPABILITIES};
use hc::types::Terminal;
use std::collections::HashMap;

/// The label on a record kept from a source that did not answer the last time it was
/// asked: the agent stays listed as last seen, and nothing can be done with it, for the
/// label's reason.
pub const STALE: &str = "pocket-stale";

#[derive(Debug, Default, PartialEq)]
pub struct Changes {
    pub upsert: Vec<Agent>,
    pub removed: Vec<String>,
}

impl Changes {
    pub fn is_empty(&self) -> bool {
        self.upsert.is_empty() && self.removed.is_empty()
    }
}

#[derive(Default)]
pub struct AgentTable {
    /// hc order, so the snapshot is stable.
    order: Vec<String>,
    agents: HashMap<String, (Agent, String)>,
    terminals: HashMap<String, Terminal>,
}

impl AgentTable {
    /// Replace the table with hc's current terminals and report what differs from before.
    /// An agent is "changed" when its serialised form is: hc noise that does not alter
    /// what the phone shows produces nothing.
    pub fn replace(&mut self, terminals: Vec<Terminal>, asks: &HashMap<String, Ask>) -> Changes {
        let mut next_order = Vec::new();
        let mut next_agents = HashMap::new();
        let mut next_terminals = HashMap::new();
        let mut changes = Changes::default();
        let proc = Proc::system();
        for t in terminals {
            let Some(mut agent) = agent_from_terminal(&t) else {
                continue;
            };
            agent.ask = asks.get(&t.address).cloned();
            agent.run_id = run_id(&t, agent.kind, &proc);
            match t.labels.get("pocket-backend").map(String::as_str) {
                Some("tmux") => crate::tmux::mark(&mut agent),
                Some("standalone") => crate::standalone::mark(&mut agent),
                _ => {}
            }
            if let Some(why) = t.labels.get(STALE) {
                agent.capabilities = Some(Vec::new());
                agent.unavailable_reasons = CAPABILITIES
                    .iter()
                    .filter(|c| **c != "launch")
                    .map(|c| (c.to_string(), why.clone()))
                    .collect();
            }
            let json = serde_json::to_string(&agent).expect("an agent serialises");
            if self.agents.get(&t.address).map(|(_, old)| old) != Some(&json) {
                changes.upsert.push(agent.clone());
            }
            next_order.push(t.address.clone());
            next_agents.insert(t.address.clone(), (agent, json));
            next_terminals.insert(t.address.clone(), t);
        }
        changes.removed = self
            .order
            .iter()
            .filter(|a| !next_agents.contains_key(*a))
            .cloned()
            .collect();
        self.order = next_order;
        self.agents = next_agents;
        self.terminals = next_terminals;
        changes
    }

    /// Sets when each agent's log last moved; returns the agents that changed by it.
    pub fn set_active(&mut self, active: &HashMap<String, u64>) -> Vec<Agent> {
        let mut changed = Vec::new();
        for (t, (agent, json)) in self.agents.iter_mut() {
            let now = active.get(t).copied();
            if agent.active_ms != now {
                agent.active_ms = now;
                *json = serde_json::to_string(&*agent).expect("an agent serialises");
                changed.push(agent.clone());
            }
        }
        changed
    }

    pub fn agents(&self) -> Vec<Agent> {
        self.order
            .iter()
            .map(|a| self.agents[a].0.clone())
            .collect()
    }

    pub fn agent(&self, terminal: &str) -> Option<&Agent> {
        self.agents.get(terminal).map(|(a, _)| a)
    }

    pub fn terminal(&self, terminal: &str) -> Option<&Terminal> {
        self.terminals.get(terminal)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn terminal(address: &str, state: &str) -> Terminal {
        serde_json::from_value(json!({
            "address": address, "cwd": "/w", "created_ms": 1, "state": "live",
            "status": {"state": state, "app": "claude-code"}, "status_ms": 5
        }))
        .unwrap()
    }

    #[test]
    fn replace_reports_only_changed_and_removed() {
        let none = HashMap::new();
        let mut table = AgentTable::default();
        let first = table.replace(
            vec![terminal("t1", "working"), terminal("t2", "idle")],
            &none,
        );
        assert_eq!(first.upsert.len(), 2, "the first fill reports everything");

        let same = table.replace(
            vec![terminal("t1", "working"), terminal("t2", "idle")],
            &none,
        );
        assert!(same.is_empty());

        let changed = table.replace(vec![terminal("t1", "blocked")], &none);
        assert_eq!(changed.upsert.len(), 1);
        assert_eq!(changed.upsert[0].terminal, "t1");
        assert_eq!(changed.removed, ["t2"]);
        assert!(table.agent("t2").is_none() && table.terminal("t2").is_none());
    }

    #[test]
    fn an_ask_is_part_of_the_agent_and_a_new_one_is_a_change() {
        let mut table = AgentTable::default();
        let ask = |id: &str| Ask {
            id: id.into(),
            kind: agents::AskKind::Permission,
            subject: "Proceed?".into(),
            command: None,
            choices: vec![],
            risk: agents::Risk::Normal,
            multi: false,
            tabs: vec![],
            tab: None,
        };
        table.replace(vec![terminal("t1", "blocked")], &HashMap::new());
        let with_ask = table.replace(
            vec![terminal("t1", "blocked")],
            &HashMap::from([("t1".to_string(), ask("a"))]),
        );
        assert_eq!(with_ask.upsert[0].ask.as_ref().unwrap().id, "a");
        let same = table.replace(
            vec![terminal("t1", "blocked")],
            &HashMap::from([("t1".to_string(), ask("a"))]),
        );
        assert!(same.is_empty());
        let other = table.replace(
            vec![terminal("t1", "blocked")],
            &HashMap::from([("t1".to_string(), ask("b"))]),
        );
        assert_eq!(other.upsert.len(), 1);
    }

    #[test]
    fn a_plain_terminal_is_listed_as_a_shell() {
        let shell: Terminal = serde_json::from_value(json!({
            "address": "t9", "argv": ["/usr/bin/zsh"], "cwd": "/w", "state": "live",
            "foreground": {"pid": 1, "name": "zsh", "argv": ["/usr/bin/zsh"], "cwd": "/w"}
        }))
        .unwrap();
        let none = HashMap::new();
        let mut table = AgentTable::default();
        assert_eq!(table.replace(vec![shell], &none).upsert.len(), 1);
        let listed = table.agents();
        assert_eq!(listed[0].kind, agents::AgentKind::Shell);
        assert!(!listed[0].has_chat);
    }
}
