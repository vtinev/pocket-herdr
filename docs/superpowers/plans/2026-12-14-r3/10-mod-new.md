# 10: `pocketd mod new <name>`

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B1 "A starter". Names from `00-contracts.md` (Starter: `pocketd mod new <name>`).

**Scope:** `pocketd/crates/pocketd/src/main.rs`, `pocketd/crates/pocketd/src/mods.rs`, `pocketd/crates/pocketd/src/starter/collect.py` (new), `pocketd/crates/pocketd/tests/mods.rs`. Do not touch anything else. Do not commit.

## Prerequisites

None. Proof that this plan has not run yet (prints `not yet`):

```sh
grep -q 'fn new_mod' pocketd/crates/pocketd/src/mods.rs && echo 'already done' || echo 'not yet'
```

## What it does

`pocketd mod new hello`, typed at the machine, makes `~/.config/pocket-herdr/mods/hello/` with a `mod.json` and a `collect.py` that works as written, and prints:

```
Made /home/u/.config/pocket-herdr/mods/hello
Try it:
  python3 /home/u/.config/pocket-herdr/mods/hello/collect.py
  /home/u/.pocket-herdr/bin/pocketd-0.10.1 mod check /home/u/.config/pocket-herdr/mods/hello
```

## Rules

1. FIRST the name is checked with the existing `valid_name` (non-empty, no `/`, not `.` or `..`). A bad name prints `"<name>" is not a mod name: one folder name, no '/', not '.' or '..'` on stderr, exits 1 and writes NOTHING, not even the mods folder. Why first: `create_dir_all` must never run for a bad name.
2. THEN the mods folder (`mods_dir(home)`) is created if missing, and the mod folder with `std::fs::create_dir` (NOT `create_dir_all`). `create_dir` fails when the folder exists, so an existing folder is never touched: print `<folder> already exists; pick another name`, exit 1.
3. `collect.py` is written first and made executable (0755); `mod.json` is written last.
4. `mod.json` is `{"name": <name>, "title": <name>, "version": "0.1.0", "icon": "disk", "collect": {"argv": ["python3", "./collect.py"], "timeout_s": 20}, "places": ["page", "home_strip", "widget"]}`, built with `json!` (never by formatting a string, since a name may hold quotes) and written pretty with a trailing newline.
5. `collect.py` is the file `pocketd/crates/pocketd/src/starter/collect.py`, embedded with `include_str!`.
6. `HOME` unset: print `HOME is not set`, exit 1.
7. Success prints the three lines above (the program in the third line is `std::env::current_exe()`, or `pocketd` when unknown) and exits 0.

## Steps

- [x] 1. Add the tests. At the END of `pocketd/crates/pocketd/tests/mods.rs` (after the last test, `bundled_plan_quotas_is_written_once`), append exactly:

```rust
/// `pocketd <args>` with HOME at `home`.
fn pocketd(home: &Path, args: &[&str]) -> std::process::Output {
    std::process::Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .args(args)
        .env("HOME", home)
        .output()
        .expect("run pocketd")
}

#[test]
fn mod_new_writes_a_starter_that_passes_mod_check() {
    let dir = tempfile::tempdir().unwrap();
    let out = pocketd(dir.path(), &["mod", "new", "hello"]);
    let stdout = String::from_utf8_lossy(&out.stdout);
    assert!(
        out.status.success(),
        "{stdout} {}",
        String::from_utf8_lossy(&out.stderr)
    );
    let folder = mods_dir(dir.path()).join("hello");
    assert!(stdout.contains(&folder.display().to_string()), "{stdout}");
    assert!(stdout.contains("mod check"), "{stdout}");
    let m: Value =
        serde_json::from_str(&fs::read_to_string(folder.join("mod.json")).unwrap()).unwrap();
    assert_eq!(m["name"], "hello");
    assert_eq!(m["places"], json!(["page", "home_strip", "widget"]));
    let mode = fs::metadata(folder.join("collect.py"))
        .unwrap()
        .permissions()
        .mode();
    assert_eq!(mode & 0o111, 0o111, "collect.py is executable");

    let check = pocketd(dir.path(), &["mod", "check", folder.to_str().unwrap()]);
    assert!(
        check.status.success(),
        "{}",
        String::from_utf8_lossy(&check.stderr)
    );
    assert_eq!(String::from_utf8_lossy(&check.stdout), "OK hello 0.1.0\n");
}

#[test]
fn mod_new_leaves_an_existing_folder_untouched() {
    let dir = tempfile::tempdir().unwrap();
    let folder = mods_dir(dir.path()).join("mine");
    fs::create_dir_all(&folder).unwrap();
    fs::write(folder.join("notes.txt"), "keep me").unwrap();
    let out = pocketd(dir.path(), &["mod", "new", "mine"]);
    assert!(!out.status.success());
    assert!(
        String::from_utf8_lossy(&out.stderr).contains("already exists"),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    assert_eq!(
        fs::read_to_string(folder.join("notes.txt")).unwrap(),
        "keep me"
    );
    assert!(!folder.join("mod.json").exists());
    assert!(!folder.join("collect.py").exists());
}

#[test]
fn mod_new_refuses_a_bad_name_and_writes_nothing() {
    let dir = tempfile::tempdir().unwrap();
    for bad in ["", ".", "..", "a/b", "/tmp/x"] {
        let out = pocketd(dir.path(), &["mod", "new", bad]);
        assert!(!out.status.success(), "{bad:?} must be refused");
        assert!(
            String::from_utf8_lossy(&out.stderr).contains("not a mod name"),
            "{bad:?}: {}",
            String::from_utf8_lossy(&out.stderr)
        );
    }
    assert!(!dir.path().join(".config").exists(), "nothing written");
    assert!(!dir.path().join("x").exists());
}
```

They use what the file already imports (`Path`, `fs`, `json`, `Value`, `PermissionsExt`) and its `mods_dir` helper. The style follows `version_prints_semver` in `pocketd/crates/pocketd/tests/cli.rs`. Run them; they must FAIL, because the `new` subcommand does not exist yet:

```sh
(cd pocketd && cargo test -p pocketd --test mods mod_new) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
```

- [x] 2. Create `pocketd/crates/pocketd/src/starter/collect.py` with exactly this content (the Disk example of docs/MODS.md, with every place and one of each common block):

```python
#!/usr/bin/env python3
# A starter mod for pocket-herdr, made by `pocketd mod new`: it shows how full the root
# disk is. Make it yours. It prints one JSON document and exits; every block it can
# print is listed in docs/MODS.md of the pocket-herdr repository.
import json
import shutil
import sys

total, used, free = shutil.disk_usage("/")
pct = round(100 * used / total) if total else 0
tone = "bad" if pct >= 90 else "warn" if pct >= 75 else "ok"
# A button's "arg" arrives as the last argument.
pressed = sys.argv[1] if len(sys.argv) > 1 else None

print(json.dumps({
    # One line on the home screen ("home_strip" in places).
    "strip": {"text": f"Disk {pct}% used", "tone": tone},
    # The home-screen widget ("widget" in places): stat, list, meters or rings.
    "widget": {"type": "stat", "items": [
        {"label": "Used", "value": f"{pct}%", "tone": tone},
        {"label": "Free", "value": f"{free // 2**30} GiB"},
    ]},
    # The mod's own page ("page" in places).
    "blocks": [
        {"type": "card", "title": "Root disk", "logo": "disk", "children": [
            {"type": "meter", "label": "Used", "value": pct, "max": 100, "suffix": "used"},
            {"type": "row", "children": [
                {"type": "stat", "label": "Free", "value": f"{free // 2**30} GiB"},
                {"type": "stat", "label": "Size", "value": f"{total // 2**30} GiB"},
            ]},
        ]},
        {"type": "badge", "text": "Starter", "tone": "ok"},
        {"type": "text", "tone": "muted",
         "text": "Refreshed." if pressed else "Edit collect.py to make this yours."},
        {"type": "list", "items": ["mod.json says where it shows", "collect.py prints this"]},
        {"type": "markdown", "text": "Every block is in **docs/MODS.md**."},
        {"type": "chart", "series": [3, 5, 2, 8, 6]},
        {"type": "button", "label": "Refresh", "arg": "refresh"},
    ],
}))
```

Make it executable and check that it prints JSON:

```sh
chmod 755 pocketd/crates/pocketd/src/starter/collect.py
python3 pocketd/crates/pocketd/src/starter/collect.py | python3 -m json.tool >/dev/null && echo ok
```

Expected: `ok`.

- [x] 3. In `pocketd/crates/pocketd/src/mods.rs`, find the end of `pub fn check` and the test module right after it:

```rust
        Err(e) => {
            let kind = e
                .data
                .as_ref()
                .and_then(|d| d["kind"].as_str())
                .unwrap_or("error");
            eprintln!("collect failed ({kind}): {}", e.message);
            1
        }
    }
}

#[cfg(test)]
mod tests {
```

Insert the block below between the closing `}` of `check` and `#[cfg(test)]`, with one blank line before and after it. Nothing else in `mods.rs` changes; `json`, `Path` and `PathBuf` are already imported at the top.

```rust
/// What `pocketd mod new` writes as `collect.py`: the Disk example with every block.
const STARTER_COLLECT: &str = include_str!("starter/collect.py");

/// `pocketd mod new <name>`: a starter mod that works as written, in a folder that did not
/// exist. Returns the folder. Never touches a folder that exists.
pub fn new_mod(home: &Path, name: &str) -> Result<PathBuf, String> {
    if !valid_name(name) {
        return Err(format!(
            "{name:?} is not a mod name: one folder name, no '/', not '.' or '..'"
        ));
    }
    let root = mods_dir(home);
    std::fs::create_dir_all(&root).map_err(|e| format!("{}: {e}", root.display()))?;
    let dir = root.join(name);
    // create_dir, not create_dir_all: it fails on a folder that exists, which stays untouched.
    std::fs::create_dir(&dir).map_err(|e| match e.kind() {
        std::io::ErrorKind::AlreadyExists => {
            format!("{} already exists; pick another name", dir.display())
        }
        _ => format!("{}: {e}", dir.display()),
    })?;
    let manifest = json!({
        "name": name,
        "title": name,
        "version": "0.1.0",
        "icon": "disk",
        "collect": {"argv": ["python3", "./collect.py"], "timeout_s": 20},
        "places": ["page", "home_strip", "widget"],
    });
    let collect = dir.join("collect.py");
    let write = || -> std::io::Result<()> {
        use std::os::unix::fs::PermissionsExt;
        std::fs::write(&collect, STARTER_COLLECT)?;
        std::fs::set_permissions(&collect, std::fs::Permissions::from_mode(0o755))?;
        let text = serde_json::to_string_pretty(&manifest).map_err(std::io::Error::other)?;
        std::fs::write(dir.join("mod.json"), text + "\n")
    };
    write().map_err(|e| format!("{}: {e}", dir.display()))?;
    Ok(dir)
}

/// The CLI side of [new_mod]: prints the folder and how to try it; the exit code.
pub fn new_cli(name: &str) -> i32 {
    let Some(home) = std::env::var_os("HOME").map(PathBuf::from) else {
        eprintln!("HOME is not set");
        return 1;
    };
    match new_mod(&home, name) {
        Ok(dir) => {
            let exe = std::env::current_exe()
                .map(|p| p.display().to_string())
                .unwrap_or_else(|_| "pocketd".into());
            println!("Made {}", dir.display());
            println!("Try it:");
            println!("  python3 {}/collect.py", dir.display());
            println!("  {exe} mod check {}", dir.display());
            0
        }
        Err(e) => {
            eprintln!("{e}");
            1
        }
    }
}
```

Check it compiles: `(cd pocketd && cargo build -p pocketd)`. A warning that `new_mod` or `new_cli` is never used is expected until step 4.

- [x] 4. In `pocketd/crates/pocketd/src/main.rs`, find:

```rust
#[derive(Subcommand)]
enum ModCommand {
    /// Run a mod's collect once and check what it prints.
    Check {
        /// The mod folder, with its mod.json.
        dir: std::path::PathBuf,
    },
}
```

Replace it with:

```rust
#[derive(Subcommand)]
enum ModCommand {
    /// Run a mod's collect once and check what it prints.
    Check {
        /// The mod folder, with its mod.json.
        dir: std::path::PathBuf,
    },
    /// Make a starter mod in ~/.config/pocket-herdr/mods/<name>/.
    New {
        /// The mod's folder name.
        name: String,
    },
}
```

Then, in `fn main`, find:

```rust
        Command::Mod {
            command: ModCommand::Check { dir },
        } => std::process::exit(mods::check(&dir)),
```

and add right after it:

```rust
        Command::Mod {
            command: ModCommand::New { name },
        } => std::process::exit(mods::new_cli(&name)),
```

- [x] 5. Run the tests; all 12 in `mods` must pass:

```sh
(cd pocketd && cargo test -p pocketd --test mods)
```

Expected: `test result: ok. 12 passed`. The first new test needs `python3` on PATH. If a test fails, compare your code with the blocks above character by character; never change the tests.

- [x] 6. Format and lint:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

If `cargo fmt --check` complains, `cargo fmt` already fixed it: run the line again. If clippy reports code you added, fix the code. Never add `#[allow(...)]`. An "unused" warning means a block above was not pasted whole.

## Tests and the rule each covers

| Test (in `pocketd/crates/pocketd/tests/mods.rs`) | Rules |
|---|---|
| `mod_new_writes_a_starter_that_passes_mod_check` (runs the real `pocketd mod check` on the result: `OK hello 0.1.0`) | 2, 3, 4, 5, 7 |
| `mod_new_leaves_an_existing_folder_untouched` (its `notes.txt` stays, no `mod.json` or `collect.py` appears) | 2 |
| `mod_new_refuses_a_bad_name_and_writes_nothing` (`""`, `.`, `..`, `a/b`, `/tmp/x`; no `.config` folder appears) | 1 |

All of this was run against a copy of the repository with exactly these blocks: 12 passed, `cargo fmt --check` and clippy clean. Clap passes an empty argument through, so `""` reaches `valid_name` and is refused there.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --test mods)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
grep -q 'pub fn new_mod(home: &Path, name: &str) -> Result<PathBuf, String>' pocketd/crates/pocketd/src/mods.rs
grep -q 'include_str!("starter/collect.py")' pocketd/crates/pocketd/src/mods.rs
grep -q 'ModCommand::New { name }' pocketd/crates/pocketd/src/main.rs
test -x pocketd/crates/pocketd/src/starter/collect.py
echo 'plan 10 ok'
```
