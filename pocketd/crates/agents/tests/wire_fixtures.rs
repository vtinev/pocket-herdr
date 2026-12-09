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
