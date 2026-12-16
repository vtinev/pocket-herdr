//! `project.context` and `project.ask`: bounded read-only repo snapshots and safe CLI Q&A.

mod common;

use common::*;
use serde_json::json;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

fn make_repo(root: &Path) {
    fs::create_dir_all(root.join("src")).unwrap();
    fs::create_dir_all(root.join("node_modules/pkg")).unwrap();
    fs::write(
        root.join("README.md"),
        "# DemoApp\nHandles billing invoices.\n",
    )
    .unwrap();
    fs::write(
        root.join("src/invoice.rs"),
        "pub fn calculate_tax(cents: u64) -> u64 {\n    cents / 5\n}\n",
    )
    .unwrap();
    fs::write(
        root.join("node_modules/pkg/index.js"),
        "function calculate_tax() { return 0; }\n",
    )
    .unwrap();
    fs::write(root.join("src/blob.bin"), b"\x00\x01\x02calculate_tax\x00").unwrap();
}

#[test]
fn context_gathers_tree_docs_and_snippets_skipping_ignored_and_binary() {
    let dir = tempfile::tempdir().unwrap();
    let repo = dir.path().join("repo");
    make_repo(&repo);
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();

    let r = phone.call(
        "project.context",
        json!({"path": repo.to_str().unwrap(), "query": "How does calculate_tax work?"}),
    );
    let res = &r["result"];
    let tree: Vec<&str> = res["tree"]
        .as_array()
        .unwrap()
        .iter()
        .map(|v| v.as_str().unwrap())
        .collect();
    assert!(tree.contains(&"README.md"), "{tree:?}");
    assert!(tree.contains(&"src/invoice.rs"), "{tree:?}");
    assert!(
        !tree.iter().any(|p| p.contains("node_modules")),
        "ignored dir leaked: {tree:?}"
    );

    let docs = res["docs"].as_array().unwrap();
    assert_eq!(docs.len(), 1);
    assert_eq!(docs[0]["path"], "README.md");
    assert!(docs[0]["text"].as_str().unwrap().contains("DemoApp"));

    let snippets = res["snippets"].as_array().unwrap();
    assert_eq!(snippets.len(), 1, "{snippets:?}");
    assert_eq!(snippets[0]["path"], "src/invoice.rs");
    assert!(snippets[0]["text"].as_str().unwrap().contains("cents / 5"));
}

#[test]
fn context_rejects_bad_paths_and_queries() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();

    let r = phone.call(
        "project.context",
        json!({"path": "relative/path", "query": "hi"}),
    );
    assert_eq!(r["error"]["code"], -32602, "{r}");

    let r = phone.call(
        "project.context",
        json!({"path": dir.path().to_str().unwrap(), "query": "   "}),
    );
    assert_eq!(r["error"]["code"], -32602, "{r}");

    let r = phone.call(
        "project.context",
        json!({"path": dir.path().to_str().unwrap(), "query": "bad\0query"}),
    );
    assert_eq!(r["error"]["code"], -32602, "{r}");
}

#[test]
fn project_ask_pipes_context_and_query_on_stdin_without_shell_injection() {
    let dir = tempfile::tempdir().unwrap();
    let repo = dir.path().join("repo");
    make_repo(&repo);
    let bin = dir.path().join("bin");
    fs::create_dir_all(&bin).unwrap();
    let cli = bin.join("claude");
    fs::write(
        &cli,
        "#!/bin/sh\necho \"argv:$*\"\necho \"cwd:$(pwd)\"\necho 'stdin:'\ncat\n",
    )
    .unwrap();
    fs::set_permissions(&cli, fs::Permissions::from_mode(0o755)).unwrap();
    fs::write(
        dir.path().join(".profile"),
        "export PATH=\"$HOME/bin:$PATH\"\n",
    )
    .unwrap();

    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("SHELL", "/bin/sh")]);
    phone.hello();

    let r = phone.call(
        "project.ask",
        json!({
            "path": repo.to_str().unwrap(),
            "query": "where is calculate_tax $(touch pwned)?",
            "cli": "claude",
            "model": "haiku"
        }),
    );
    let text = r["result"]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("{r}"));
    assert!(
        text.contains(
            "argv:-p --tools  --strict-mcp-config --permission-mode dontAsk --model haiku\n"
        ),
        "{text}"
    );
    assert!(text.contains("calculate_tax"), "{text}");
    assert!(text.contains("$(touch pwned)"), "{text}");
    assert!(!dir.path().join("pwned").exists());
    assert!(!repo.join("pwned").exists());
    assert!(r["result"]["sources"].as_array().unwrap().len() >= 2);
}

#[test]
fn context_never_quotes_secret_files() {
    let dir = tempfile::tempdir().unwrap();
    let repo = dir.path().join("repo");
    fs::create_dir_all(repo.join(".secrets")).unwrap();
    fs::create_dir_all(repo.join("src")).unwrap();
    fs::write(repo.join(".env"), "STRIPE_KEY=sk_live_hidden\n").unwrap();
    fs::write(repo.join(".secrets/notes.txt"), "stripe sk_live_hidden\n").unwrap();
    fs::write(repo.join("id_ed25519"), "stripe sk_live_hidden\n").unwrap();
    fs::write(repo.join("server.pem"), "stripe sk_live_hidden\n").unwrap();
    fs::write(repo.join("api_tokens.json"), "stripe sk_live_hidden\n").unwrap();
    for name in [
        "prod.env",
        "env.local",
        "app.env.production",
        "main.tfvars",
        "terraform.tfstate",
        "kubeconfig",
        "my-service-account.json",
        "proj-firebase-adminsdk-x1.json",
        "apikey.txt",
        "api_key.txt",
        ".htpasswd",
        "htpasswd",
        "client.ovpn",
        "tokens.json",
        "passwords.txt",
        "secrets.yaml",
        "secret_key.txt",
        "apiToken.json",
    ] {
        fs::write(repo.join(name), "stripe sk_live_hidden\n").unwrap();
    }
    fs::write(repo.join("src/pay.rs"), "fn stripe_key() {}\n").unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();

    let r = phone.call(
        "project.context",
        json!({"path": repo.to_str().unwrap(), "query": "where is the stripe key"}),
    );
    let res = &r["result"];
    let paths: Vec<&str> = res["snippets"]
        .as_array()
        .unwrap()
        .iter()
        .map(|s| s["path"].as_str().unwrap())
        .collect();
    assert_eq!(paths, ["src/pay.rs"]);
    assert!(!res.to_string().contains("sk_live_hidden"), "{res}");
    // The tree lists no secret names either.
    let tree: Vec<&str> = res["tree"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p.as_str().unwrap())
        .collect();
    assert_eq!(tree, ["src/", "src/pay.rs"], "{tree:?}");
}

#[test]
fn context_keeps_code_named_like_secrets_and_drops_key_lines() {
    let dir = tempfile::tempdir().unwrap();
    let repo = dir.path().join("repo");
    fs::create_dir_all(&repo).unwrap();
    fs::write(repo.join("tokenizer.rs"), "fn stripe_tokenize() {}\n").unwrap();
    fs::write(repo.join("token.rs"), "fn stripe_token() {}\n").unwrap();
    fs::write(repo.join("password_reset.rs"), "fn stripe_reset() {}\n").unwrap();
    fs::write(
        repo.join("notes.md"),
        "stripe notes\nstripe sk-abcdefghijklmnopqrstuv\nstripe AKIAABCDEFGHIJKLMNOP\n\
         stripe ghp_abcdefghijklmnopqrstuvwx\nstripe xoxb-123-abc\n\
         stripe -----BEGIN RSA PRIVATE KEY-----\nstripe sk-short\n",
    )
    .unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let r = phone.call(
        "project.context",
        json!({"path": repo.to_str().unwrap(), "query": "stripe"}),
    );
    let res = &r["result"];
    let mut paths: Vec<&str> = res["snippets"]
        .as_array()
        .unwrap()
        .iter()
        .map(|s| s["path"].as_str().unwrap())
        .collect();
    paths.sort();
    assert_eq!(
        paths,
        ["notes.md", "password_reset.rs", "token.rs", "tokenizer.rs"]
    );
    let text = res.to_string();
    for leaked in [
        "sk-abcdefghijklmnopqrstuv",
        "AKIAABCDEFGHIJKLMNOP",
        "ghp_abcdef",
        "xoxb-",
        "PRIVATE KEY",
    ] {
        assert!(!text.contains(leaked), "{leaked} leaked: {text}");
    }
    assert!(text.contains("sk-short"), "short, not a key: {text}");
}
