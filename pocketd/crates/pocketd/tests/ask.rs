//! Answering a permission prompt: only the prompt the person saw, only when it is still there.

mod common;

use common::*;
use serde_json::{json, Value};

const BASH_PROMPT: &str = "claude/bash-permission/screens/05-blocked.txt";
const EDIT_PROMPT: &str = "claude/edit-and-todo/screens/05-blocked.txt";
const WORKING: &str = "claude/bash-permission/screens/04-working.txt";

/// A phone attached to one blocked Claude agent whose screen shows `screens` in turn.
fn blocked_agent(dir: &std::path::Path, screens: &[&str]) -> (FakeHc, Phone) {
    let hc = FakeHc::start(dir, vec![claude_terminal("t1", "/w/ask", "blocked")]);
    let texts: Vec<String> = screens.iter().map(|s| fixture_screen(s)).collect();
    let refs: Vec<&str> = texts.iter().map(String::as_str).collect();
    hc.set_screens(&refs);
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    (hc, phone)
}

fn ask_of(phone: &mut Phone) -> Value {
    let snap = phone.call("agents.subscribe", json!({}));
    snap["result"]["agents"][0]["ask"].clone()
}

#[test]
fn a_blocked_agent_carries_its_prompt() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = blocked_agent(dir.path(), &[BASH_PROMPT]);
    let ask = ask_of(&mut phone);
    assert_eq!(ask["command"], "touch marker.txt && ls -la");
    assert_eq!(ask["kind"], "permission");
    assert_eq!(ask["risk"], "normal");
    assert_eq!(ask["choices"].as_array().unwrap().len(), 4);
}

#[test]
fn answer_on_the_cursor_row_presses_only_enter_after_a_reread() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = blocked_agent(dir.path(), &[BASH_PROMPT]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert_eq!(r["result"], json!({}));
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["enter"]})],
        "never a digit that selects at once"
    );
}

/// The Bash approval with the cursor on option `n` (1 to 4).
fn bash_prompt_on(n: usize) -> String {
    let text = fixture_screen(BASH_PROMPT).replacen("❯ 1. Yes", "  1. Yes", 1);
    let row = format!("   {n}. ");
    text.replacen(&row, &format!(" ❯ {n}. "), 1)
}

#[test]
fn a_claude_approval_moves_the_cursor_then_waits_then_enters() {
    let dir = tempfile::tempdir().unwrap();
    let (on_1, on_4) = (fixture_screen(BASH_PROMPT), bash_prompt_on(4));
    // hello, answer, then the first re-read still shows the old cursor, the second the new.
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_1, &on_1, &on_1, &on_4]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "4"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.keys_sent(),
        [
            json!({"terminal": "t1", "keys": ["down", "down", "down"]}),
            json!({"terminal": "t1", "keys": ["enter"]}),
        ]
    );
}

#[test]
fn a_claude_approval_never_presses_enter_if_the_cursor_is_elsewhere() {
    let dir = tempfile::tempdir().unwrap();
    // The arrow landed one row short: Enter would pick "always allow".
    let (on_1, on_2) = (fixture_screen(BASH_PROMPT), bash_prompt_on(2));
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_1, &on_1, &on_2]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "4"}),
    );
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["down", "down", "down"]})],
        "Enter must never be pressed"
    );
}

#[test]
fn answer_refuses_when_prompt_changed() {
    let dir = tempfile::tempdir().unwrap();
    // The first read (when the agent showed up) sees one prompt; the read at answer time another.
    let (hc, mut phone) = blocked_agent(dir.path(), &[BASH_PROMPT, EDIT_PROMPT]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert_eq!(r["error"]["code"], -32020);
    assert!(
        hc.keys_sent().is_empty(),
        "nothing may be pressed for a prompt the person did not see"
    );
}

#[test]
fn answer_with_no_prompt_is_no_prompt() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = blocked_agent(dir.path(), &[BASH_PROMPT, WORKING]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert_eq!(r["error"]["code"], -32021);
    assert!(hc.keys_sent().is_empty());
}

#[test]
fn an_unknown_choice_presses_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = blocked_agent(dir.path(), &[BASH_PROMPT]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "9"}),
    );
    assert_eq!(r["error"]["code"], -32602);
    assert!(hc.keys_sent().is_empty());
}

#[test]
fn the_prompt_follows_the_agent_when_it_becomes_blocked() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/ask", "working")]);
    hc.set_screens(&[&fixture_screen(BASH_PROMPT)]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let snap = phone.call("agents.subscribe", json!({}));
    assert!(snap["result"]["agents"][0]["ask"].is_null());

    let mut blocked = claude_terminal("t1", "/w/ask", "blocked");
    blocked["status_ms"] = json!(1_796_816_200_000u64);
    hc.set_terminals(vec![blocked]);
    let changed = phone.notification("agents.changed");
    let agent = &changed["params"]["upsert"][0];
    assert_eq!(agent["phase"], "needs_you");
    assert_eq!(agent["ask"]["command"], "touch marker.txt && ls -la");
}

#[test]
fn a_second_answer_for_the_same_prompt_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    // hc presses keys only after a quiet moment, so the screen still shows the prompt when a
    // second tap arrives: pressing again would hit whatever comes next.
    let (hc, mut phone) = blocked_agent(dir.path(), &[BASH_PROMPT, BASH_PROMPT, BASH_PROMPT]);
    let ask = ask_of(&mut phone);
    let params = json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"});
    assert_eq!(
        phone.call("ask.answer", params.clone())["result"],
        json!({})
    );
    let again = phone.call("ask.answer", params);
    assert_eq!(again["error"]["code"], -32021);
    assert_eq!(hc.keys_sent().len(), 1, "one answer per prompt");
}

#[test]
fn a_changed_prompt_is_pushed_so_the_card_is_never_left_without_a_question() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = blocked_agent(dir.path(), &[BASH_PROMPT, EDIT_PROMPT]);
    let old = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": old["id"], "choice_id": "1"}),
    );
    assert_eq!(r["error"]["code"], -32020);
    let changed = phone.notification("agents.changed");
    let new = &changed["params"]["upsert"][0]["ask"];
    assert!(!new.is_null());
    assert_ne!(
        new["id"], old["id"],
        "the phone now has the prompt that is really on screen"
    );
}

const TRUST: &str = "claude/bash-permission/screens/02-blocked.txt";

/// The trust screen with the cursor on "Yes".
fn trust_on_yes() -> String {
    fixture_screen(TRUST)
        .replace("❯ No, exit", "  No, exit")
        .replace("  Yes, I trust this folder", "❯ Yes, I trust this folder")
}

fn trust_agent(dir: &std::path::Path, screens: &[&str]) -> (FakeHc, Phone) {
    let hc = FakeHc::start(dir, vec![claude_terminal("t1", "/w/ask", "blocked")]);
    hc.set_screens(screens);
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    (hc, phone)
}

#[test]
fn no_exit_presses_esc_whatever_the_cursor_does() {
    let dir = tempfile::tempdir().unwrap();
    let (on_no, on_yes) = (fixture_screen(TRUST), trust_on_yes());
    // The cursor has moved to Yes by the time the answer is read: Enter would trust the folder.
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_no, &on_yes]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert_eq!(r["result"], json!({}));
    assert_eq!(hc.keys_sent(), [json!({"terminal": "t1", "keys": ["esc"]})]);
}

#[test]
fn yes_moves_then_checks_the_cursor_before_enter() {
    let dir = tempfile::tempdir().unwrap();
    let (on_no, on_yes) = (fixture_screen(TRUST), trust_on_yes());
    // read at hello, read at answer, read after the arrow.
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_no, &on_no, &on_yes]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"}),
    );
    assert_eq!(r["result"], json!({}));
    assert_eq!(
        hc.keys_sent(),
        [
            json!({"terminal": "t1", "keys": ["down"]}),
            json!({"terminal": "t1", "keys": ["enter"]}),
        ]
    );
}

#[test]
fn yes_is_refused_when_the_cursor_is_not_on_yes_after_the_arrow() {
    let dir = tempfile::tempdir().unwrap();
    let on_no = fixture_screen(TRUST);
    // The arrow did not land: the screen still has the cursor on "No, exit".
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_no, &on_no, &on_no]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"}),
    );
    assert_eq!(r["error"]["code"], -32022);
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["down"]})],
        "Enter must never be pressed"
    );
}

fn yes_params(ask: &Value) -> Value {
    json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"})
}

#[test]
fn yes_waits_for_the_cursor_to_move_before_enter() {
    let dir = tempfile::tempdir().unwrap();
    let (on_no, on_yes) = (fixture_screen(TRUST), trust_on_yes());
    // hello, answer, then the first re-read still shows No, the second shows Yes.
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_no, &on_no, &on_no, &on_yes]);
    let ask = ask_of(&mut phone);
    let r = phone.call("ask.answer", yes_params(&ask));
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.keys_sent(),
        [
            json!({"terminal": "t1", "keys": ["down"]}),
            json!({"terminal": "t1", "keys": ["enter"]}),
        ]
    );
}

#[test]
fn yes_gives_up_if_the_cursor_never_moves() {
    let dir = tempfile::tempdir().unwrap();
    let on_no = fixture_screen(TRUST);
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_no]);
    let ask = ask_of(&mut phone);
    let r = phone.call("ask.answer", yes_params(&ask));
    assert_eq!(r["error"]["code"], -32022);
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["down"]})],
        "Enter must never be pressed"
    );
}

#[test]
fn a_failed_reread_lets_the_person_try_again() {
    let dir = tempfile::tempdir().unwrap();
    let (on_no, on_yes) = (fixture_screen(TRUST), trust_on_yes());
    // hello, answer, the re-read fails; then the retry's answer read and re-read work.
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_no, &on_no, READ_FAILS, &on_no, &on_yes]);
    let ask = ask_of(&mut phone);
    let failed = phone.call("ask.answer", yes_params(&ask));
    assert!(!failed["error"].is_null(), "{failed}");
    let again = phone.call("ask.answer", yes_params(&ask));
    assert_eq!(again["result"], json!({}), "{again}");
    assert_eq!(
        hc.keys_sent().last(),
        Some(&json!({"terminal": "t1", "keys": ["enter"]}))
    );
}

const QUESTION: &str = "claude/ask-question/screens/01-ask.txt";

/// The question with the cursor on option `n` (1 to 3).
fn question_on(n: usize) -> String {
    let rows = ["1. Red", "2. Green", "3. Blue"];
    let mut text = fixture_screen(QUESTION).replace("❯ 1. Red", "  1. Red");
    text = text.replace(&format!("  {}", rows[n - 1]), &format!("❯ {}", rows[n - 1]));
    text
}

#[test]
fn answering_moves_the_cursor_then_waits_then_enters() {
    let dir = tempfile::tempdir().unwrap();
    let (on_1, on_3) = (question_on(1), question_on(3));
    // hello, answer, then the first re-read still shows the old cursor, the second the new.
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_1, &on_1, &on_1, &on_3]);
    let ask = ask_of(&mut phone);
    assert_eq!(ask["kind"], "question");
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "3"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.keys_sent(),
        [
            json!({"terminal": "t1", "keys": ["down", "down"]}),
            json!({"terminal": "t1", "keys": ["enter"]}),
        ]
    );
}

#[test]
fn a_question_answer_never_presses_enter_if_the_cursor_is_elsewhere() {
    let dir = tempfile::tempdir().unwrap();
    let on_1 = question_on(1);
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_1]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"}),
    );
    assert_eq!(r["error"]["code"], -32022);
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["down"]})],
        "Enter must never be pressed"
    );
}

#[test]
fn a_permission_screen_stays_a_permission_when_hc_says_question() {
    let dir = tempfile::tempdir().unwrap();
    // hc's status kind may be stale (the question just answered): the screen decides.
    let mut term = claude_terminal("t1", "/w/ask", "blocked");
    term["status"]["kind"] = json!("question");
    let hc = FakeHc::start(dir.path(), vec![term]);
    hc.set_screens(&[&fixture_screen(BASH_PROMPT)]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let ask = ask_of(&mut phone);
    assert_eq!(ask["kind"], "permission");
    assert_eq!(ask["risk"], "normal");
    assert_eq!(ask["choices"][0]["primary"], true);
}

/// A multi-select screen the way Claude draws it: three options, the type-it-yourself row and
/// Submit; `ticked` for rows 1 to 3 and the cursor on row 1 to 5 (5 is Submit).
fn multi_screen(ticked: [bool; 3], cursor: usize) -> String {
    let mut out = format!("{}\n  Ask · Toppings\n\n", "─".repeat(60));
    out += "  Which toppings do you want on the test pizza?\n";
    for (i, label) in ["Cheese", "Olives", "Mushrooms"].iter().enumerate() {
        let on = if cursor == i + 1 { "❯" } else { " " };
        let b = if ticked[i] { "✔" } else { " " };
        out += &format!(
            "  {on} {}. [{b}] {label}\n           A line about {label}.\n",
            i + 1
        );
    }
    let on = if cursor == 4 { "❯" } else { " " };
    out += &format!("  {on} 4. [ ] Type something else\n");
    out += &if cursor == 5 {
        "  ❯    Submit\n\n  ↑/↓ to navigate · enter to confirm · esc to cancel\n".to_string()
    } else {
        "       Submit\n\n  ↑/↓ to navigate · space to toggle · esc to cancel\n".to_string()
    };
    out
}

fn multi_agent(dir: &std::path::Path, screens: &[String]) -> (FakeHc, Phone) {
    let refs: Vec<&str> = screens.iter().map(String::as_str).collect();
    trust_agent(dir, &refs)
}

fn submit_params(ask: &Value, ids: &[&str]) -> Value {
    json!({"terminal": "t1", "ask_id": ask["id"], "choice_ids": ids})
}

#[test]
fn submitting_toggles_only_what_differs_then_submits() {
    let dir = tempfile::tempdir().unwrap();
    let none = multi_screen([false; 3], 1);
    // hello, the answer's read, then one read after each move or Space.
    let (hc, mut phone) = multi_agent(
        dir.path(),
        &[
            none.clone(),
            none,
            multi_screen([true, false, false], 1),
            multi_screen([true, false, false], 3),
            multi_screen([true, false, true], 3),
            multi_screen([true, false, true], 5),
        ],
    );
    let ask = ask_of(&mut phone);
    assert_eq!(ask["multi"], true);
    let r = phone.call("ask.answer", submit_params(&ask, &["1", "3"]));
    assert_eq!(r["result"], json!({}), "{r}");
    let keys = |k: &[&str]| json!({"terminal": "t1", "keys": k});
    assert_eq!(
        hc.keys_sent(),
        [
            keys(&["space"]),
            keys(&["down", "down"]),
            keys(&["space"]),
            keys(&["down", "down"]),
            keys(&["enter"]),
        ]
    );
}

#[test]
fn submit_is_never_pressed_unless_the_ticked_set_matches() {
    let dir = tempfile::tempdir().unwrap();
    let none = multi_screen([false; 3], 1);
    // The Space lands on another row: the box asked for never shows ticked.
    let (hc, mut phone) = multi_agent(
        dir.path(),
        &[none.clone(), none, multi_screen([false, true, false], 1)],
    );
    let ask = ask_of(&mut phone);
    let r = phone.call("ask.answer", submit_params(&ask, &["1"]));
    assert_eq!(
        r["error"]["code"], -32022,
        "a walk that cannot be confirmed: {r}"
    );
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["space"]})]
    );
}

#[test]
fn nothing_ticked_and_nothing_asked_goes_straight_to_submit() {
    let dir = tempfile::tempdir().unwrap();
    let none = multi_screen([false; 3], 1);
    let (hc, mut phone) = multi_agent(
        dir.path(),
        &[none.clone(), none, multi_screen([false; 3], 5)],
    );
    let ask = ask_of(&mut phone);
    let r = phone.call("ask.answer", submit_params(&ask, &[]));
    assert_eq!(r["result"], json!({}), "{r}");
    let keys = |k: &[&str]| json!({"terminal": "t1", "keys": k});
    assert_eq!(
        hc.keys_sent(),
        [keys(&["down", "down", "down", "down"]), keys(&["enter"])]
    );
}

#[test]
fn an_unavailable_choice_says_to_answer_it_at_the_desk() {
    let dir = tempfile::tempdir().unwrap();
    // A multi-select inside an agy call with several questions was never captured: shown,
    // answered at the desk.
    let screen = fixture_screen("agy/prompts/question-multi/screens/01-first-option.txt")
        .replace("Question 1/1:", "Question 1/2:");
    let (hc, mut phone) = agy_agent(dir.path(), &[screen]);
    let ask = ask_of(&mut phone);
    assert_eq!(ask["choices"][0]["unavailable"], "Answer it at the desk");
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert!(
        r["error"]["message"]
            .as_str()
            .unwrap()
            .to_lowercase()
            .contains("answer it at the desk"),
        "{r}"
    );
    assert!(hc.keys_sent().is_empty());
}

#[test]
fn a_multi_select_tab_ticks_its_set_presses_next_and_pushes_the_review() {
    let dir = tempfile::tempdir().unwrap();
    let screens = |name: &str| fixture_screen(&format!("claude/ask-question/screens/{name}.txt"));
    let page = screens("15-tabs-multi-page");
    let ticked_1 = page
        .replace("[ ] Cheese", "[✔] Cheese")
        .replace("Toppings   Submit", "Toppings ✔   Submit");
    let ticked_1_on_3 = screens("16-tabs-multi-ticked-1-and-3").replace("[✔] Olives", "[ ] Olives");
    // hello, the answer's read, then a read after each move or Space, then the follow-up
    // reads after Next (the review tab).
    let (hc, mut phone) = multi_agent(
        dir.path(),
        &[
            page.clone(),
            page,
            ticked_1,
            ticked_1_on_3,
            screens("16-tabs-multi-ticked-1-and-3"),
            screens("17-tabs-multi-cursor-on-next"),
            screens("18-tabs-multi-review"),
        ],
    );
    let ask = ask_of(&mut phone);
    assert_eq!(ask["tab"], "Toppings");
    let r = phone.call("ask.answer", submit_params(&ask, &["1", "3"]));
    assert_eq!(r["result"], json!({}), "{r}");
    let keys = |k: &[&str]| json!({"terminal": "t1", "keys": k});
    assert_eq!(
        hc.keys_sent(),
        [
            keys(&["space"]),
            keys(&["down", "down"]),
            keys(&["space"]),
            keys(&["down", "down"]),
            keys(&["enter"]),
        ]
    );
    // The screen moved to the review tab: the phone is told, so the card is never left empty.
    let changed = phone.notification("agents.changed");
    let next = &changed["params"]["upsert"][0]["ask"];
    assert_eq!(next["tab"], "Submit");
    assert_eq!(next["choices"][0]["label"], "Submit answers");
}

#[test]
fn a_tabbed_question_answers_the_current_tab_and_moves_on() {
    let dir = tempfile::tempdir().unwrap();
    let tab1 = |n: usize| {
        let t = fixture_screen("claude/ask-question/screens/04-ask-two-questions.txt");
        if n == 2 {
            t.replace("❯ 1. Red", "  1. Red")
                .replace("    2. Green", "  ❯ 2. Green")
        } else {
            t
        }
    };
    let tab2 = fixture_screen("claude/ask-question/screens/11-tabs-second-question.txt");
    // hello, the answer's read, the read after the arrow, the read after Enter.
    let (hc, mut phone) = multi_agent(dir.path(), &[tab1(1), tab1(1), tab1(2), tab2]);
    let ask = ask_of(&mut phone);
    assert_eq!(ask["tab"], "Colour");
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.keys_sent(),
        [
            json!({"terminal": "t1", "keys": ["down"]}),
            json!({"terminal": "t1", "keys": ["enter"]}),
        ]
    );
    // The screen moved to the next tab: the phone is told, and may answer it.
    let changed = phone.notification("agents.changed");
    let next = &changed["params"]["upsert"][0]["ask"];
    assert_eq!(next["tab"], "Size");
    assert_ne!(next["id"], ask["id"]);
}

#[test]
fn the_review_tab_offers_submit() {
    let dir = tempfile::tempdir().unwrap();
    let review = fixture_screen("claude/ask-question/screens/12-tabs-review.txt");
    let (hc, mut phone) = multi_agent(dir.path(), &[review]);
    let ask = ask_of(&mut phone);
    assert_eq!(ask["tab"], "Submit");
    assert_eq!(ask["choices"][0]["label"], "Submit answers");
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["enter"]})]
    );
}

#[test]
fn a_retry_waits_for_earlier_arrows_to_land() {
    let dir = tempfile::tempdir().unwrap();
    let (on_1, on_3) = (question_on(1), question_on(3));
    // hello, the answer read and the five waits show the old cursor: the arrows are still
    // queued in hc. The retry's first read is old too, then the cursor lands on 3 and holds.
    let (hc, mut phone) = trust_agent(
        dir.path(),
        &[
            &on_1, &on_1, &on_1, &on_1, &on_1, &on_1, &on_1, &on_1, &on_3,
        ],
    );
    let ask = ask_of(&mut phone);
    let params = json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "3"});
    let first = phone.call("ask.answer", params.clone());
    assert_eq!(first["error"]["code"], -32022);
    let retry = phone.call("ask.answer", params);
    assert_eq!(retry["result"], json!({}), "{retry}");
    assert_eq!(
        hc.keys_sent(),
        [
            json!({"terminal": "t1", "keys": ["down", "down"]}),
            json!({"terminal": "t1", "keys": ["enter"]}),
        ],
        "the arrows are never sent twice"
    );
}

fn terminal_at(state: &str, status_ms: u64) -> Value {
    let mut t = claude_terminal("t1", "/w/ask", state);
    t["status_ms"] = json!(status_ms);
    t
}

#[test]
fn pending_arrows_are_forgotten_when_the_prompt_goes() {
    let dir = tempfile::tempdir().unwrap();
    let (on_1, on_3) = (question_on(1), question_on(3));
    let mut screens: Vec<&str> = vec![&on_1; 10];
    screens.push(&on_3);
    let hc = FakeHc::start(dir.path(), vec![terminal_at("blocked", 1_796_816_100_000)]);
    hc.set_screens(&screens);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let ask = ask_of(&mut phone);
    let params = json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "3"});
    // hello and the answer's read, then five waits: the arrows never show. Pending.
    let first = phone.call("ask.answer", params.clone());
    assert_eq!(first["error"]["code"], -32022);
    // The agent works on, then asks the same thing again: what was pending is long gone.
    hc.set_terminals(vec![terminal_at("working", 1_796_816_200_000)]);
    phone.notification("agents.changed");
    hc.set_terminals(vec![terminal_at("blocked", 1_796_816_300_000)]);
    phone.notification("agents.changed");
    let retry = phone.call("ask.answer", params);
    assert_eq!(retry["result"], json!({}), "{retry}");
    let down = json!({"terminal": "t1", "keys": ["down", "down"]});
    assert_eq!(
        hc.keys_sent(),
        [
            down.clone(),
            down,
            json!({"terminal": "t1", "keys": ["enter"]})
        ],
        "a prompt that came back is read fresh: no waiting on arrows that are gone"
    );
}

#[test]
fn a_failed_enter_send_never_leads_to_a_second_enter() {
    let dir = tempfile::tempdir().unwrap();
    let on_1 = question_on(1);
    let next = fixture_screen(BASH_PROMPT);
    // hello, the answer's read, the cursor check; then what comes next is another prompt.
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_1, &on_1, &on_1, &next]);
    hc.fail_enter();
    let ask = ask_of(&mut phone);
    let params = json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"});
    let first = phone.call("ask.answer", params.clone());
    assert!(first["error"].is_object(), "{first}");
    // The Enter may have been queued: whatever the screen shows now, nothing more is pressed.
    let retry = phone.call("ask.answer", params);
    assert!(retry["error"].is_object(), "{retry}");
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["enter"]})],
        "one Enter, ever"
    );
}

#[test]
fn a_failed_enter_on_submit_never_leads_to_a_second_enter() {
    let dir = tempfile::tempdir().unwrap();
    let on_submit = multi_screen([false; 3], 5);
    let (hc, mut phone) = multi_agent(dir.path(), &[on_submit]);
    hc.fail_enter();
    let ask = ask_of(&mut phone);
    let params = submit_params(&ask, &[]);
    assert!(phone.call("ask.answer", params.clone())["error"].is_object());
    assert!(phone.call("ask.answer", params)["error"].is_object());
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["enter"]})]
    );
}

#[test]
fn a_walk_timeout_is_unconfirmed_and_reread() {
    let dir = tempfile::tempdir().unwrap();
    let none = multi_screen([false; 3], 1);
    // hello, the answer's read, five waits that never show the box ticked; then the screen
    // as it really is: the Space did land late.
    let late = multi_screen([true, false, false], 1);
    let (_hc, mut phone) = multi_agent(
        dir.path(),
        &[
            none.clone(),
            none.clone(),
            none.clone(),
            none.clone(),
            none.clone(),
            none.clone(),
            none,
            late,
        ],
    );
    let ask = ask_of(&mut phone);
    let r = phone.call("ask.answer", submit_params(&ask, &["1"]));
    assert_eq!(r["error"]["code"], -32022, "{r}");
    // The cached ask was dropped and the current screen pushed, with the ticks on it now.
    let changed = phone.notification("agents.changed");
    let now = &changed["params"]["upsert"][0]["ask"];
    assert_eq!(now["choices"][0]["checked"], true, "{changed}");
}

#[test]
fn a_slow_next_tab_is_read_again_on_refresh() {
    let dir = tempfile::tempdir().unwrap();
    let t1 = |n: usize| {
        let t = fixture_screen("claude/ask-question/screens/04-ask-two-questions.txt");
        if n == 2 {
            t.replace("❯ 1. Red", "  1. Red")
                .replace("    2. Green", "  ❯ 2. Green")
        } else {
            t
        }
    };
    let tab2 = fixture_screen("claude/ask-question/screens/11-tabs-second-question.txt");
    // hello, answer, cursor check, then five reads that still show tab one; later tab two.
    let mut screens = vec![t1(1), t1(1)];
    screens.extend(vec![t1(2); 6]);
    screens.push(tab2);
    let (hc, mut phone) = multi_agent(dir.path(), &screens);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    // Any later refresh must read the screen again, not trust the old prompt.
    hc.set_terminals(vec![claude_terminal("t1", "/w/ask", "blocked")]);
    let changed = phone.notification("agents.changed");
    assert_eq!(changed["params"]["upsert"][0]["ask"]["tab"], "Size");
}

#[test]
fn a_ticked_unoffered_row_is_never_submitted() {
    let dir = tempfile::tempdir().unwrap();
    let screen = multi_screen([true, false, false], 5).replace("4. [ ] Type", "4. [✔] Type");
    let (hc, mut phone) = multi_agent(dir.path(), &[screen]);
    let ask = ask_of(&mut phone);
    let r = phone.call("ask.answer", submit_params(&ask, &["1"]));
    assert!(r["error"].is_object(), "{r}");
    assert!(hc.keys_sent().is_empty(), "{:?}", hc.keys_sent());
}

#[test]
fn a_single_choice_timeout_is_unconfirmed() {
    let dir = tempfile::tempdir().unwrap();
    let on_1 = question_on(1);
    let (_hc, mut phone) = trust_agent(dir.path(), &[&on_1]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"}),
    );
    assert_eq!(r["error"]["code"], -32022);
    assert_eq!(r["error"]["message"], "Couldn't confirm; look again");
}

#[test]
fn a_failed_enter_says_check_the_desk() {
    let dir = tempfile::tempdir().unwrap();
    let on_1 = question_on(1);
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_1]);
    hc.fail_enter();
    let ask = ask_of(&mut phone);
    let params = json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"});
    // The send failed, so nobody knows if it landed; the retry says the same, not "gone".
    for _ in 0..2 {
        let r = phone.call("ask.answer", params.clone());
        assert_eq!(r["error"]["code"], -32022, "{r}");
        assert_eq!(
            r["error"]["message"],
            "Couldn't tell if it was sent. Check the desk."
        );
    }
    assert_eq!(hc.keys_sent().len(), 1, "one Enter, ever");
}

fn agy_agent(dir: &std::path::Path, screens: &[String]) -> (FakeHc, Phone) {
    let hc = FakeHc::start(dir, vec![agy_terminal("t1", "/w/ask", "blocked")]);
    let refs: Vec<&str> = screens.iter().map(String::as_str).collect();
    hc.set_screens(&refs);
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    (hc, phone)
}

const AGY_SHELL: &str = "agy/prompts/shell-command/screens/01-first-option.txt";
const AGY_MULTI: &str = "agy/prompts/question-multi/screens/01-first-option.txt";

/// agy's shell prompt with the cursor on option `n`.
fn agy_shell_on(n: usize) -> String {
    let text = fixture_screen(AGY_SHELL).replacen("> 1. Yes", "  1. Yes", 1);
    let marker = format!("  {n}. ");
    let at = text.find(&marker).unwrap();
    format!(
        "{}> {}{}",
        &text[..at],
        &text[at + 2..at + marker.len()],
        &text[at + marker.len()..]
    )
}

#[test]
fn agy_answers_a_permission_by_moving_the_cursor_then_enter() {
    let dir = tempfile::tempdir().unwrap();
    let (on_1, on_4) = (agy_shell_on(1), agy_shell_on(4));
    let (hc, mut phone) = agy_agent(dir.path(), &[on_1.clone(), on_1, on_4]);
    let ask = ask_of(&mut phone);
    assert_eq!(ask["kind"], "permission");
    assert_eq!(ask["command"], "touch marker2.txt && ls");
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "4"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.keys_sent(),
        [
            json!({"terminal": "t1", "keys": ["down", "down", "down"]}),
            json!({"terminal": "t1", "keys": ["enter"]}),
        ],
        "never a digit that selects at once"
    );
}

/// agy's multi-select with `ticked` rows 1-3 and the cursor on row `cursor`.
fn agy_multi(ticked: [bool; 3], cursor: usize) -> String {
    let mut text = fixture_screen(AGY_MULTI).replacen("> 1. [ ]", "  1. [ ]", 1);
    for (i, on) in ticked.iter().enumerate() {
        if *on {
            text = text.replacen(
                &format!("  {}. [ ]", i + 1),
                &format!("  {}. [x]", i + 1),
                1,
            );
        }
    }
    let marker = format!("  {cursor}. ");
    let at = text.find(&marker).unwrap();
    let text = format!(
        "{}> {}{}",
        &text[..at],
        &text[at + 2..at + marker.len()],
        &text[at + marker.len()..]
    );
    if cursor == 4 {
        // On the Write-in row Enter opens a text field: agy says so in the footer.
        return text.replace("enter Submit", "enter Write-in");
    }
    text
}

#[test]
fn agy_multi_toggles_what_differs_then_enters_without_a_submit_row() {
    let dir = tempfile::tempdir().unwrap();
    let none = agy_multi([false; 3], 1);
    let (hc, mut phone) = agy_agent(
        dir.path(),
        &[
            none.clone(),
            none,
            agy_multi([true, false, false], 1),
            agy_multi([true, false, false], 3),
            agy_multi([true, false, true], 3),
        ],
    );
    let ask = ask_of(&mut phone);
    assert_eq!(ask["multi"], true);
    let r = phone.call("ask.answer", submit_params(&ask, &["1", "3"]));
    assert_eq!(r["result"], json!({}), "{r}");
    let keys = |k: &[&str]| json!({"terminal": "t1", "keys": k});
    assert_eq!(
        hc.keys_sent(),
        [
            keys(&["space"]),
            keys(&["down", "down"]),
            keys(&["space"]),
            keys(&["enter"]),
        ]
    );
}

#[test]
fn agy_multi_is_never_submitted_unless_the_set_matches() {
    let dir = tempfile::tempdir().unwrap();
    let none = agy_multi([false; 3], 1);
    // The Space lands on another row: the set never matches.
    let (hc, mut phone) = agy_agent(
        dir.path(),
        &[none.clone(), none, agy_multi([false, true, false], 1)],
    );
    let ask = ask_of(&mut phone);
    let r = phone.call("ask.answer", submit_params(&ask, &["1"]));
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["space"]})]
    );
}

fn codex_agent(dir: &std::path::Path, screens: &[String]) -> (FakeHc, Phone) {
    let mut term = claude_terminal("t1", "/w/ask", "blocked");
    term["status"]["app"] = json!("codex");
    term["argv"] = json!(["/bin/codex"]);
    let hc = FakeHc::start(dir, vec![term]);
    let refs: Vec<&str> = screens.iter().map(String::as_str).collect();
    hc.set_screens(&refs);
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    (hc, phone)
}

#[test]
fn a_codex_approval_moves_the_cursor_then_enters_never_a_letter() {
    let dir = tempfile::tempdir().unwrap();
    let f = |n: &str| {
        fixture_screen(&format!(
            "codex/prompts/exec-approval-shell/screens/{n}.txt"
        ))
    };
    let (first, moved) = (f("01-first-option"), f("02-moved-down"));
    let (hc, mut phone) = codex_agent(dir.path(), &[first.clone(), first, moved]);
    let ask = ask_of(&mut phone);
    assert_eq!(ask["kind"], "permission");
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.keys_sent(),
        [
            json!({"terminal": "t1", "keys": ["down"]}),
            json!({"terminal": "t1", "keys": ["enter"]}),
        ]
    );
}

#[test]
fn a_codex_strip_question_opens_the_picker_before_answering() {
    let dir = tempfile::tempdir().unwrap();
    let f = |n: &str| fixture_screen(&format!("codex/prompts/question-single/screens/{n}.txt"));
    let (strip, first, moved) = (
        f("01-queued-banner"),
        f("02-first-option"),
        f("03-moved-down"),
    );
    // hello and the answer's read show the strip; after shift+left the picker; after the
    // arrow the cursor is on Green.
    let (hc, mut phone) = codex_agent(dir.path(), &[strip.clone(), strip, first, moved]);
    let ask = ask_of(&mut phone);
    assert_eq!(ask["kind"], "question");
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    let keys = |k: &[&str]| json!({"terminal": "t1", "keys": k});
    assert_eq!(
        hc.keys_sent(),
        [keys(&["shift+left"]), keys(&["down"]), keys(&["enter"])],
        "open the picker, then move, then Enter"
    );
}

#[test]
fn nothing_but_the_opener_is_pressed_if_the_picker_never_shows() {
    let dir = tempfile::tempdir().unwrap();
    let strip = fixture_screen("codex/prompts/question-single/screens/01-queued-banner.txt");
    let (hc, mut phone) = codex_agent(dir.path(), &[strip]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["shift+left"]})]
    );
}

#[test]
fn codex_follows_a_call_with_several_questions() {
    let dir = tempfile::tempdir().unwrap();
    let f = |n: &str| {
        fixture_screen(&format!(
            "codex/prompts/question-multi-as-three/screens/{n}.txt"
        ))
    };
    let (first, second) = (f("02-first-question"), f("03-second-question"));
    // The picker is open on question one (cursor on Yes). Answering Yes presses Enter; the
    // screen then shows question two, which the phone is told about.
    let (_hc, mut phone) = codex_agent(dir.path(), &[first.clone(), first.clone(), first, second]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    let changed = phone.notification("agents.changed");
    assert_eq!(
        changed["params"]["upsert"][0]["ask"]["subject"],
        "Include ham?"
    );
}

#[test]
fn agy_follows_a_call_with_two_questions() {
    let dir = tempfile::tempdir().unwrap();
    let f = |n: &str| fixture_screen(&format!("agy/prompts/question-two/screens/{n}.txt"));
    let (first, second) = (f("01-first-question"), f("03-second-question"));
    // Question one, cursor on red: Enter answers it and agy shows question two, which the
    // phone is told about.
    let (hc, mut phone) = agy_agent(dir.path(), &[first.clone(), first.clone(), first, second]);
    let ask = ask_of(&mut phone);
    assert_eq!(ask["subject"], "colour");
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["enter"]})]
    );
    let changed = phone.notification("agents.changed");
    assert_eq!(changed["params"]["upsert"][0]["ask"]["subject"], "fruit");
}

#[test]
fn agy_multi_enter_is_pressed_on_a_ticked_row() {
    let dir = tempfile::tempdir().unwrap();
    let none = agy_multi([false; 3], 1);
    let (hc, mut phone) = agy_agent(
        dir.path(),
        &[none.clone(), none, agy_multi([true, false, false], 1)],
    );
    let ask = ask_of(&mut phone);
    let r = phone.call("ask.answer", submit_params(&ask, &["1"]));
    assert_eq!(r["result"], json!({}), "{r}");
    let keys = |k: &[&str]| json!({"terminal": "t1", "keys": k});
    assert_eq!(hc.keys_sent(), [keys(&["space"]), keys(&["enter"])]);
}

#[test]
fn agy_multi_never_submits_from_write_in() {
    let dir = tempfile::tempdir().unwrap();
    // The set already matches but the cursor sits on Write-in, where Enter opens a text field.
    let on_write_in = agy_multi([true, false, false], 4);
    let (hc, mut phone) = agy_agent(
        dir.path(),
        &[
            on_write_in.clone(),
            on_write_in,
            agy_multi([true, false, false], 3),
        ],
    );
    let ask = ask_of(&mut phone);
    let r = phone.call("ask.answer", submit_params(&ask, &["1"]));
    assert_eq!(r["result"], json!({}), "{r}");
    let keys = |k: &[&str]| json!({"terminal": "t1", "keys": k});
    assert_eq!(
        hc.keys_sent(),
        [keys(&["up"]), keys(&["enter"])],
        "off the Write-in row first, confirmed, then Enter"
    );
}

#[test]
fn a_picker_showing_another_question_is_pushed_not_dropped() {
    let dir = tempfile::tempdir().unwrap();
    let strip = fixture_screen("codex/prompts/question-single/screens/01-queued-banner.txt");
    let other =
        fixture_screen("codex/prompts/question-multi-as-three/screens/02-first-question.txt");
    let (hc, mut phone) = codex_agent(dir.path(), &[strip.clone(), strip, other]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "1"}),
    );
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["shift+left"]})]
    );
    let changed = phone.notification("agents.changed");
    assert_eq!(
        changed["params"]["upsert"][0]["ask"]["subject"],
        "Include cheese?"
    );
}

#[test]
fn a_cursor_wait_seeing_another_prompt_pushes_it() {
    let dir = tempfile::tempdir().unwrap();
    let on_1 = question_on(1);
    let other = fixture_screen(BASH_PROMPT);
    // hello, the answer's read, then after the arrow a different prompt is on screen.
    let (hc, mut phone) = trust_agent(dir.path(), &[&on_1, &on_1, &other]);
    let ask = ask_of(&mut phone);
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "t1", "ask_id": ask["id"], "choice_id": "2"}),
    );
    assert_eq!(r["error"]["code"], -32020, "{r}");
    assert_eq!(
        hc.keys_sent(),
        [json!({"terminal": "t1", "keys": ["down"]})]
    );
    let changed = phone.notification("agents.changed");
    assert_eq!(
        changed["params"]["upsert"][0]["ask"]["command"],
        "touch marker.txt && ls -la"
    );
}

/// Seen on the owner's phone: the agent blocked before its dialog was drawn, the one read
/// found nothing, and no card ever came while typing was refused ("Answer it from its card").
/// pocketd keeps looking while a blocked agent shows no prompt yet.
#[test]
fn a_prompt_drawn_after_the_agent_blocks_still_reaches_the_phone() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = blocked_agent(dir.path(), &[WORKING, BASH_PROMPT]);
    assert_eq!(
        ask_of(&mut phone),
        Value::Null,
        "not drawn yet at the first read"
    );
    let changed = phone.notification("agents.changed");
    let ask = &changed["params"]["upsert"][0]["ask"];
    assert_eq!(ask["command"], "touch marker.txt && ls -la", "{changed}");
}
