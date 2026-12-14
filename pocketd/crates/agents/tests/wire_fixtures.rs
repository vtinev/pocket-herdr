use agents::{Agent, Ask, ChatEvent, Cursor};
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
