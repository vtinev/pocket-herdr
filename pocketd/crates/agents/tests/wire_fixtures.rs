use agents::{Agent, Ask, ChatEvent, Cursor, CAPABILITIES};
use serde::{de::DeserializeOwned, Serialize};
use serde_json::Value;

fn roundtrip<T: DeserializeOwned + Serialize>(name: &str) {
    let path = format!(
        "{}/../../../fixtures/wire/{name}",
        env!("CARGO_MANIFEST_DIR")
    );
    let raw = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("{path}: {e}"));
    let original: Value = serde_json::from_str(&raw).unwrap();
    let typed: T =
        serde_json::from_value(original.clone()).unwrap_or_else(|e| panic!("{name}: {e}"));
    assert_eq!(
        serde_json::to_value(&typed).unwrap(),
        original,
        "{name} must roundtrip unchanged"
    );
}

#[test]
fn every_wire_fixture_roundtrips() {
    roundtrip::<Agent>("agent.json");
    roundtrip::<Ask>("ask.json");
    roundtrip::<Cursor>("cursor.json");
    for f in [
        "chat-message.json",
        "chat-thinking.json",
        "chat-tool.json",
        "chat-plan.json",
        "chat-subagent.json",
        "chat-notice.json",
    ] {
        roundtrip::<ChatEvent>(f);
    }
}

#[test]
fn an_agents_run_id_roundtrips_and_is_left_out_when_absent() {
    let path = format!(
        "{}/../../../fixtures/wire/agent.json",
        env!("CARGO_MANIFEST_DIR")
    );
    let mut json: Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
    let absent: Agent = serde_json::from_value(json.clone()).unwrap();
    assert_eq!(absent.run_id, None);
    assert!(serde_json::to_value(&absent)
        .unwrap()
        .get("run_id")
        .is_none());

    json["run_id"] = Value::from("p4242-1796114800000");
    let present: Agent = serde_json::from_value(json.clone()).unwrap();
    assert_eq!(present.run_id.as_deref(), Some("p4242-1796114800000"));
    assert_eq!(serde_json::to_value(&present).unwrap(), json);
}

fn agent_fixture() -> Value {
    let path = format!(
        "{}/../../../fixtures/wire/agent.json",
        env!("CARGO_MANIFEST_DIR")
    );
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

#[test]
fn a_herdr_core_agent_carries_no_backend_fields() {
    let agent: Agent = serde_json::from_value(agent_fixture()).unwrap();
    assert_eq!(agent.backend, None);
    assert_eq!(agent.capabilities, None);
    assert!(agent.unavailable_reasons.is_empty());
    let out = serde_json::to_value(&agent).unwrap();
    for key in ["backend", "capabilities", "unavailable_reasons"] {
        assert!(out.get(key).is_none(), "{key} must be left out: {out}");
    }
    assert_eq!(out, agent_fixture());
}

#[test]
fn a_tmux_agent_roundtrips_with_its_capabilities_and_reasons() {
    let mut json = agent_fixture();
    json["terminal"] = Value::from("tmux-3");
    json["backend"] = Value::from("tmux");
    json["capabilities"] = serde_json::json!(["screen", "history"]);
    json["unavailable_reasons"] = serde_json::json!({
        "model": "Model control isn't available for tmux yet",
        "send": "Not available for tmux yet",
    });
    let agent: Agent = serde_json::from_value(json.clone()).unwrap();
    assert_eq!(agent.backend.as_deref(), Some("tmux"));
    assert_eq!(
        agent.capabilities,
        Some(vec!["screen".to_string(), "history".to_string()])
    );
    assert_eq!(
        agent.unavailable_reasons["model"],
        "Model control isn't available for tmux yet"
    );
    assert_eq!(serde_json::to_value(&agent).unwrap(), json);
    // An empty list grants nothing and is kept, unlike an absent one.
    json["capabilities"] = serde_json::json!([]);
    let none: Agent = serde_json::from_value(json.clone()).unwrap();
    assert_eq!(none.capabilities, Some(vec![]));
    assert_eq!(serde_json::to_value(&none).unwrap(), json);
}

#[test]
fn the_capability_names_are_the_nine_of_the_contract() {
    assert_eq!(
        CAPABILITIES,
        [
            "screen",
            "history",
            "keys",
            "send",
            "answer",
            "launch",
            "interrupt",
            "end",
            "model"
        ]
    );
}
