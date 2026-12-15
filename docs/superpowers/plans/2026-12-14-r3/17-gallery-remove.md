# 17: `gallery.remove`

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B3, fourth checkbox (removal). Names from `00-contracts.md` (Gallery RPCs: `gallery.remove {"id", "expect": "<digest>"}`; Error code `MODS_ERROR` -32061).

**Scope:** `pocketd/crates/pocketd/src/gallery.rs`, `pocketd/crates/pocketd/src/serve.rs` (one line), `pocketd/crates/pocketd/tests/mods.rs`. Do not touch anything else. Do not commit.

## Prerequisites

Plan 16. Proof (prints `ok`):

```sh
grep -q 'pub fn install(home: &Path, params: &Value) -> Result<Value, RpcError>' pocketd/crates/pocketd/src/gallery.rs && echo ok
```

## The RPC

`gallery.remove {"id", "expect": "<digest>"}` → the entry of `gallery.status` for that id after removal (`"state": "absent"`, `"installed": null`, `"digest": null`). The phone confirms with a hold before it sends this (plan B5); here the `expect` digest is the server's half of that confirmation.

## Rules

1. `id` as for install (catalogue only; `plan-quotas` → `bundled`; other → `unknown`). `expect` must be a string; null or missing → `INVALID_PARAMS` (-32602). Removing "nothing" is not a thing.
2. Lock (`busy` when held), recover this id, read the state again under the lock, then the same check as install: `unmanaged` → `unmanaged`, `modified` → `modified`, machine digest ≠ `expect` → `stale`. Only an unmodified gallery copy is ever removed.
3. A settings file the person added (`config.json`) → refuse with `has_files`, message `<folder> holds config.json that you added; remove the folder yourself`. Why: removal never deletes something the person wrote.
4. Removal is all at once: `rename(mods/<id>, mods-work/removing-<id>)`, then delete `removing-<id>` and `previous-<id>`. A removal stopped after the rename is finished by the next recover (plan 16 already deletes `removing-<id>`).

## Steps

- [ ] 1. Add the tests. At the END of `pocketd/crates/pocketd/tests/mods.rs`, append exactly:

```rust
#[test]
fn gallery_remove_takes_only_what_the_phone_saw() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call(
        "gallery.install",
        json!({"id": "system-load", "expect": null}),
    );
    let digest = r["result"]["digest"].as_str().unwrap().to_string();
    let r = phone.call(
        "gallery.remove",
        json!({"id": "system-load", "expect": "sha256:old"}),
    );
    assert_eq!(r["error"]["data"]["kind"], "stale", "{r}");
    assert!(mods_dir(dir.path()).join("system-load/mod.json").is_file());
    let r = phone.call(
        "gallery.remove",
        json!({"id": "system-load", "expect": digest}),
    );
    assert_eq!(r["result"]["state"], "absent", "{r}");
    assert!(!mods_dir(dir.path()).join("system-load").exists());
    assert!(!work_dir(dir.path()).join("removing-system-load").exists());

    // A settings file the person added is never removed with the mod.
    phone.call("gallery.install", json!({"id": "git-work", "expect": null}));
    let config = mods_dir(dir.path()).join("git-work/config.json");
    fs::write(&config, r#"{"roots": ["~/code"]}"#).unwrap();
    let e = gallery_entry(&mut phone, "git-work");
    assert_eq!(e["state"], "managed", "settings are not a change: {e}");
    let r = phone.call(
        "gallery.remove",
        json!({"id": "git-work", "expect": e["digest"]}),
    );
    assert_eq!(r["error"]["data"]["kind"], "has_files", "{r}");
    assert!(config.is_file());
}

#[test]
fn gallery_remove_refuses_what_it_does_not_own() {
    let dir = tempfile::tempdir().unwrap();
    make_mod(
        dir.path(),
        "disk",
        manifest("disk", json!(["./collect.sh"]), None),
        "echo '{}'",
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("gallery.remove", json!({"id": "disk", "expect": null}));
    assert_eq!(r["error"]["code"], -32602, "expect is a digest: {r}");
    let r = phone.call(
        "gallery.remove",
        json!({"id": "plan-quotas", "expect": "x"}),
    );
    assert_eq!(r["error"]["data"]["kind"], "bundled", "{r}");
    let r = phone.call("gallery.remove", json!({"id": "nope", "expect": "x"}));
    assert_eq!(r["error"]["data"]["kind"], "unknown", "{r}");
    let r = phone.call(
        "gallery.remove",
        json!({"id": "disk", "expect": "sha256:0"}),
    );
    assert_eq!(r["error"]["data"]["kind"], "unmanaged", "{r}");
    assert!(mods_dir(dir.path()).join("disk/collect.sh").is_file());

    // A gallery mod the person changed.
    let r = phone.call(
        "gallery.install",
        json!({"id": "system-load", "expect": null}),
    );
    let digest = r["result"]["digest"].clone();
    let notes = mods_dir(dir.path()).join("system-load/notes.txt");
    fs::write(&notes, "mine").unwrap();
    let r = phone.call(
        "gallery.remove",
        json!({"id": "system-load", "expect": digest}),
    );
    assert_eq!(r["error"]["data"]["kind"], "modified", "{r}");
    assert!(notes.is_file());
}
```

Style: plan 16's `gallery_install_writes_a_fresh_mod_once`. Run them; they must FAIL (`gallery.remove` is an unknown method):

```sh
(cd pocketd && cargo test -p pocketd --test mods gallery_remove) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
```

- [ ] 2. In `pocketd/crates/pocketd/src/gallery.rs`, find the end of `pub fn install` and the test module after it:

```rust
    recover(home, m.id); // the old copy becomes previous-<id>
    Ok(entry(home, m))
}

#[cfg(test)]
mod tests {
```

and insert between the `}` of `install` and `#[cfg(test)]` (one blank line on each side):

```rust
/// `gallery.remove {id, expect}`: remove an unmodified gallery mod, all at once.
pub fn remove(home: &Path, params: &Value) -> Result<Value, RpcError> {
    let m = find(params)?;
    let Some(expect) = params["expect"].as_str() else {
        return Err(RpcError::new(
            INVALID_PARAMS,
            "expect: the digest gallery.status gave",
        ));
    };
    let _lock = lock(home)?;
    recover(home, m.id);
    let found = inspect(home, m);
    check_expect(home, m, &found, Some(expect))?;
    let dest = mods_dir(home).join(m.id);
    if !found.settings.is_empty() {
        return Err(mods_error(
            "has_files",
            format!(
                "{} holds {} that you added; remove the folder yourself",
                dest.display(),
                found.settings.join(", ")
            ),
        ));
    }
    let work = work_dir(home);
    let removing = work.join(format!("removing-{}", m.id));
    fs::rename(&dest, &removing).map_err(|e| io_error("removing", e))?;
    let _ = fs::remove_dir_all(&removing);
    let _ = fs::remove_dir_all(work.join(format!("previous-{}", m.id)));
    Ok(entry(home, m))
}

```

- [ ] 3. In `pocketd/crates/pocketd/src/serve.rs`, find:

```rust
            "gallery.install" => crate::gallery::install(&self.home, params),
```

and add right after it:

```rust
            "gallery.remove" => crate::gallery::remove(&self.home, params),
```

- [ ] 4. Run the tests; all 28 in `mods` must pass:

```sh
(cd pocketd && cargo test -p pocketd --test mods)
```

Expected: `test result: ok. 28 passed`. Never change the tests.

- [ ] 5. Format and lint:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

Never add `#[allow(...)]`.

## Tests and the rule each covers

| Test (in `pocketd/crates/pocketd/tests/mods.rs`) | Rules |
|---|---|
| `gallery_remove_takes_only_what_the_phone_saw` (a wrong digest → `stale` and the mod stays; the right one → `absent`, folder gone, no `removing-` left; Git work with a `config.json` → `has_files`, the file stays) | 2, 3, 4 |
| `gallery_remove_refuses_what_it_does_not_own` (null `expect` → -32602; Plan Quotas → `bundled`; `nope` → `unknown`; a hand-made `disk` → `unmanaged`, untouched; System load with an extra `notes.txt` → `modified`, the file stays) | 1, 2 |

Run against a copy of the repository with exactly these blocks: 28 passed, clippy clean.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --test mods)
(cd pocketd && cargo test -p pocketd --bin pocketd gallery)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
grep -q 'pub fn remove(home: &Path, params: &Value) -> Result<Value, RpcError>' pocketd/crates/pocketd/src/gallery.rs
grep -q '"gallery.remove" => crate::gallery::remove(&self.home, params),' pocketd/crates/pocketd/src/serve.rs
! grep -q 'Command' pocketd/crates/pocketd/src/gallery.rs
echo 'plan 17 ok'
```
