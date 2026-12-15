# 23. Mods from git, part 4 of 4: `mods.fetch`, `mods.install` and `pocketd mod add <url>`

**Scope:** `pocketd/crates/pocketd/src/mod_source.rs`, `pocketd/crates/pocketd/src/serve.rs`,
`pocketd/crates/pocketd/src/main.rs`, `pocketd/crates/pocketd/tests/mods.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B4, bullet "Two steps from the phone":
the RPCs of `00-contracts.md` and the command typed at the machine.

**Prerequisites:** plan 22 done. Proof (must print `ok`):

```sh
grep -q 'pub fn install(home: &Path, stage: &str, commit: &str)' pocketd/crates/pocketd/src/mod_source.rs && ! grep -q '"mods.fetch"' pocketd/crates/pocketd/src/serve.rs && echo ok
```

## Behaviour (rules)

1. RPC `mods.fetch {"url"}`: answered on its own tokio task (a clone may take a minute and the
   link must keep flowing), like `mods.run`. Before hello → the same `hello_first()` error as
   `mods.run`. FIRST `parse_url` (a refused URL never reaches git), THEN `mod_source::fetch`.
   Result as plan 21a rule 6. Missing `url` → `INVALID_PARAMS` (-32602) `url is required`.
2. RPC `mods.install {"stage", "commit"}` → `mod_source::install`; both params required
   (`INVALID_PARAMS` otherwise). It is a quick rename, so it stays in `dispatch` after the hello
   check, next to `mods.list`.
3. `pocketd mod add <url>` at the machine: refuses a bad URL on stderr with exit code 1 before
   anything runs; else fetches and prints, then asks
   `Install it on this machine? Type y and Enter to install: `. Only the exact answer `y`
   (spaces around it ignored) installs; anything else deletes the stage, prints
   `Nothing installed.` and exits 1. It prints, in this order:
   `<title> <version> (<name>)`, `from    <url>`, `commit  <commit>`,
   `runs    <argv as one line>  (only once you switch it on)`, `files:` then one line per file
   `  <path> (<size> bytes)`, and when it replaces an earlier install
   `replaces commit <old>; changed: <a>, <b>`. After installing:
   `Installed in ~/.config/pocket-herdr/mods/<name>. It is off: switch it on in the app, Settings > Mods.`
   and exit 0.
4. `pub fn argv_line(argv: &[String]) -> String` joins with one space; an item that is empty or
   holds whitespace is written with Rust's `{:?}` (double quotes, escapes). Table (computed):
   `["python3", "./collect.py"]` → `python3 ./collect.py`; `["sh", "-c", "rm -rf ~"]` →
   `sh -c "rm -rf ~"`; `["a", ""]` → `a ""`.

Tests: unit `argv_reads_as_one_line` (4) and `mod_add_installs_only_after_y` (3, with a local
repository: `n` installs nothing and removes the stage, `y` installs); integration in
`tests/mods.rs`: `fetch_refuses_a_hostile_url_and_runs_nothing` (1: `ext::`, `--upload-pack=`,
`file://`, `ssh://` refused with `bad_url`, no marker file, no staging folder),
`fetch_without_git_says_so` (1: `PATH` set to an empty folder, a valid URL gives `no_git`; git
never starts, so nothing reaches the network), `install_takes_only_a_stage_pocketd_made` (2),
`mod_add_at_the_machine_refuses_a_bad_url` (3).

## Steps

- [ ] 1. **Add the failing tests.** In `mod_source.rs`, at the end of `mod tests` (before its
  closing `}`, the last line of the file), add:

```rust
    #[test]
    fn argv_reads_as_one_line() {
        let argv = |a: &[&str]| a.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(
            argv_line(&argv(&["python3", "./collect.py"])),
            "python3 ./collect.py"
        );
        assert_eq!(
            argv_line(&argv(&["sh", "-c", "rm -rf ~"])),
            "sh -c \"rm -rf ~\""
        );
        assert_eq!(argv_line(&argv(&["a", ""])), "a \"\"");
    }

    #[tokio::test]
    async fn mod_add_installs_only_after_y() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(tmp.path(), &[("mod.json", &manifest("disk"))]);
        let source = Source::Local(src.clone());
        let mut out = Vec::new();
        let code = add(&home, &source, &mut "n\n".as_bytes(), &mut out).await;
        let text = String::from_utf8(out).unwrap();
        assert_eq!(code, 1);
        assert!(text.contains("Disk 1.0.0 (disk)"), "{text}");
        assert!(text.contains(&format!("commit  {}", head(&src))), "{text}");
        assert!(text.contains("runs    python3 ./collect.py"), "{text}");
        assert!(text.contains("Nothing installed."), "{text}");
        assert!(!mods_dir(&home).join("disk").exists());
        assert_eq!(stages(&home), 0);
        let mut out = Vec::new();
        let code = add(&home, &source, &mut "y\n".as_bytes(), &mut out).await;
        assert_eq!(code, 0, "{}", String::from_utf8_lossy(&out));
        assert!(mods_dir(&home).join("disk/mod.json").exists());
    }
```

  At the end of `pocketd/crates/pocketd/tests/mods.rs` (after every test already there) add:

```rust
#[test]
fn fetch_refuses_a_hostile_url_and_runs_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let marker = dir.path().join("marker");
    let (_hc, mut phone) = phone(dir.path());
    for url in [
        format!("ext::sh -c touch% {}", marker.display()),
        format!("--upload-pack=touch {}", marker.display()),
        "file:///etc".to_string(),
        "ssh://git@example.com/a/b".to_string(),
    ] {
        let r = phone.call("mods.fetch", json!({"url": url}));
        assert_eq!(r["error"]["code"], -32061, "{r}");
        assert_eq!(r["error"]["data"]["kind"], "bad_url", "{r}");
    }
    assert!(!marker.exists());
    assert!(!dir
        .path()
        .join(".config/pocket-herdr/mods-work/git-fetch")
        .exists());
}

#[test]
fn fetch_without_git_says_so() {
    let dir = tempfile::tempdir().unwrap();
    let empty = dir.path().join("empty-path");
    fs::create_dir_all(&empty).unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("PATH", empty.to_str().unwrap())]);
    phone.hello();
    // A valid URL: refused only because git cannot start, so nothing reaches the network.
    let r = phone.call("mods.fetch", json!({"url": "https://example.invalid/a/b"}));
    assert_eq!(r["error"]["data"]["kind"], "no_git", "{r}");
    assert_eq!(
        r["error"]["message"],
        "git is not installed on this machine"
    );
}

#[test]
fn install_takes_only_a_stage_pocketd_made() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    for stage in ["../../.ssh", "0123456789abcdef", ""] {
        let r = phone.call(
            "mods.install",
            json!({"stage": stage, "commit": "0".repeat(40)}),
        );
        assert_eq!(r["error"]["data"]["kind"], "no_stage", "{stage:?}: {r}");
    }
    let r = phone.call("mods.install", json!({"stage": "0123456789abcdef"}));
    assert_eq!(r["error"]["code"], -32602, "commit is required: {r}");
}

#[test]
fn mod_add_at_the_machine_refuses_a_bad_url() {
    let dir = tempfile::tempdir().unwrap();
    let out = std::process::Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .args(["mod", "add", "ssh://git@example.com/a/b"])
        .env("HOME", dir.path())
        .output()
        .unwrap();
    assert_eq!(out.status.code(), Some(1));
    let err = String::from_utf8_lossy(&out.stderr);
    assert!(err.contains("https://"), "{err}");
    assert!(!mods_dir(dir.path()).exists());
}
```

  Check: unit tests FAIL to compile (``cannot find function `argv_line` ``) and the new
  integration tests fail:

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep -q 'cannot find' && echo "unit fails as expected")
(cd pocketd && cargo test -p pocketd --test mods fetch_ 2>&1 | grep -q 'FAILED' && echo "rpc fails as expected")
```

- [ ] 2. **The command's code.** In `mod_source.rs` insert this block above the two lines
  `#[cfg(test)]` / `mod tests {` at the start of a line (NOT the indented `#[cfg(test)]` lines),
  directly after `fn discard`, with one empty line before `#[cfg(test)]`:

```rust
/// argv as one line to read: an empty item or one with whitespace is quoted.
pub fn argv_line(argv: &[String]) -> String {
    argv.iter()
        .map(|a| {
            if a.is_empty() || a.chars().any(char::is_whitespace) {
                format!("{a:?}")
            } else {
                a.clone()
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// `pocketd mod add`: fetch, print what was fetched, install only after a typed `y`.
/// Returns the exit code.
pub async fn add(
    home: &Path,
    source: &Source,
    input: &mut impl std::io::BufRead,
    out: &mut impl std::io::Write,
) -> i32 {
    let v = match fetch(home, source).await {
        Ok(v) => v,
        Err(e) => {
            let _ = writeln!(out, "{}", e.message);
            return 1;
        }
    };
    let s = |k: &str| v[k].as_str().unwrap_or("").to_string();
    let argv: Vec<String> = v["argv"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|a| a.as_str().map(str::to_string))
        .collect();
    let _ = writeln!(out, "{} {} ({})", s("title"), s("version"), s("name"));
    let _ = writeln!(out, "from    {}", source.url());
    let _ = writeln!(out, "commit  {}", s("commit"));
    let _ = writeln!(
        out,
        "runs    {}  (only once you switch it on)",
        argv_line(&argv)
    );
    let _ = writeln!(out, "files:");
    for f in v["files"].as_array().into_iter().flatten() {
        let _ = writeln!(
            out,
            "  {} ({} bytes)",
            f["path"].as_str().unwrap_or(""),
            f["size"]
        );
    }
    if let Some(r) = v.get("replaces") {
        let changed: Vec<&str> = r["changed"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .collect();
        let _ = writeln!(
            out,
            "replaces commit {}; changed: {}",
            r["commit"].as_str().unwrap_or(""),
            changed.join(", ")
        );
    }
    let _ = write!(
        out,
        "Install it on this machine? Type y and Enter to install: "
    );
    let _ = out.flush();
    let mut answer = String::new();
    let _ = input.read_line(&mut answer);
    if answer.trim() != "y" {
        discard(home, &s("stage"));
        let _ = writeln!(out, "Nothing installed.");
        return 1;
    }
    match install(home, &s("stage"), &s("commit")) {
        Ok(_) => {
            let _ = writeln!(
                out,
                "Installed in ~/.config/pocket-herdr/mods/{}. It is off: switch it on in the app, Settings > Mods.",
                s("name")
            );
            0
        }
        Err(e) => {
            let _ = writeln!(out, "{}", e.message);
            1
        }
    }
}

/// `pocketd mod add <url>` at the machine: the exit code.
pub fn add_cli(url: &str) -> i32 {
    let source = match parse_url(url) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("{}", e.message);
            return 1;
        }
    };
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_default();
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .expect("tokio runtime");
    let stdin = std::io::stdin();
    runtime.block_on(add(
        &home,
        &source,
        &mut stdin.lock(),
        &mut std::io::stdout(),
    ))
}

```

- [ ] 3. **`main.rs`.** In `enum ModCommand`, after the `Check { ... },` variant (and after any
  other variant another plan added), add as the last variant:

```rust
    /// Fetch a mod from an https git URL, show what it is, install it after a typed y.
    Add {
        /// https://<host>/<path> of a git repository with a mod.json at the top.
        url: String,
    },
```

  In `fn main`, directly after the arm

```rust
        Command::Mod {
            command: ModCommand::Check { dir },
        } => std::process::exit(mods::check(&dir)),
```

  add the arm:

```rust
        Command::Mod {
            command: ModCommand::Add { url },
        } => std::process::exit(mod_source::add_cli(&url)),
```

- [ ] 4. **`serve.rs`.** Three edits in `pocketd/crates/pocketd/src/serve.rs`:
  (a) in `async fn handle`, directly above these lines

```rust
        // `git` may be slow: answered on its own task too.
        if method == "project.info" && !id.is_null() {
```

  add:

```rust
        // A clone may take a minute: on its own task too.
        if method == "mods.fetch" && !id.is_null() {
            self.spawn_mod_fetch(id, &req["params"]);
            return;
        }
```

  (b) directly above the line
  `    async fn dispatch(&mut self, method: &str, params: &Value) -> Result<Value, RpcError> {`
  add this method (it copies the shape of `fn spawn_mod_run` just above):

```rust
    fn spawn_mod_fetch(&self, id: &Value, params: &Value) {
        let source = (|| {
            if self.hc.is_none() {
                return Err(hello_first());
            }
            crate::mod_source::parse_url(param_str(params, "url")?)
        })();
        let (out, id, home) = (self.out.clone(), id.clone(), self.home.clone());
        tokio::spawn(async move {
            let result = match source {
                Ok(source) => crate::mod_source::fetch(&home, &source).await,
                Err(e) => Err(e),
            };
            match result {
                Ok(v) => out.response(&id, v),
                Err(e) => out.error(&id, &e),
            }
        });
    }

```

  (c) in `dispatch`, directly after the line
  `            "mods.list" => Ok(crate::mods::list(&self.home)),` add:

```rust
            "mods.install" => crate::mod_source::install(
                &self.home,
                param_str(params, "stage")?,
                param_str(params, "commit")?,
            ),
```

  Check:

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep 'test result')
(cd pocketd && cargo test -p pocketd --test mods 2>&1 | grep 'test result')
```

  The first must say `ok. 18 passed`, the second `0 failed`.

- [ ] 5. **Format and lint, now without `-A dead_code`.** `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy -p pocketd --all-targets -- -D warnings)` prints no `warning` or
  `error`. Everything in `mod_source.rs` is used now; if clippy reports dead code, a step above
  was missed: do it, do not delete code and do not add `#[allow(...)]`.

## Final check

```sh
set -e
cd pocketd
cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep -q 'test result: ok. 18 passed'
cargo test -p pocketd --test mods 2>&1 | grep -q 'test result: ok'
cargo test -p pocketd --test cli 2>&1 | grep -q 'test result: ok'
cargo fmt --check
cargo clippy -p pocketd --all-targets -- -D warnings
grep -q '"mods.fetch" && !id.is_null()' crates/pocketd/src/serve.rs
grep -q '"mods.install" => crate::mod_source::install(' crates/pocketd/src/serve.rs
grep -q 'ModCommand::Add { url }' crates/pocketd/src/main.rs
grep -q 'Type y and Enter to install' crates/pocketd/src/mod_source.rs
! grep -q 'allow(' crates/pocketd/src/mod_source.rs
cargo run -q -p pocketd -- mod add ssh://example.com/a/b 2>&1 | grep -q 'not a URL pocketd accepts' || { echo "mod add did not refuse"; exit 1; }
echo "plan 23 ok"
```
