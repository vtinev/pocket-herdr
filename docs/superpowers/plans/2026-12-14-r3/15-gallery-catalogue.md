# 15: The gallery catalogue and the phone's copy of it

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B3, third checkbox. Names from `00-contracts.md` (Catalogue: `pocketd/crates/pocketd/src/gallery.rs`; phone copy `app/assets/gallery.json` made by `tool/build-gallery.sh`).

**Scope:** `pocketd/crates/pocketd/src/gallery.rs` (new), `pocketd/crates/pocketd/src/main.rs`, `pocketd/crates/pocketd/Cargo.toml`, `pocketd/Cargo.lock` (cargo updates it itself), `pocketd/crates/pocketd/tests/mods.rs`, `tool/build-gallery.sh` (new), `tool/check.sh`, `app/assets/gallery.json` (new, generated), `app/pubspec.yaml`. Do not touch anything else. Do not commit.

## Prerequisites

Plans 10 and 14. Proof (prints `ok`):

```sh
test -f pocketd/mods/system-load/collect.py && grep -q 'fn pocketd(home: &Path' pocketd/crates/pocketd/tests/mods.rs && echo ok
```

## What it is

`gallery.rs` embeds the four gallery mods (Plan Quotas, Disk, Git work, System load) with `include_str!`: id, a one-line `about`, the programs each `needs`, and its files. Its digest is computed from those files. A hidden CLI command, `pocketd mod gallery-json`, prints the catalogue; `tool/build-gallery.sh` writes that into `app/assets/gallery.json` (the phone's offline copy, read by the app's gallery page in plan B5). Nothing is installed by this plan; plans 16–17 add the RPCs.

`app/assets/gallery.json` (keys sorted, as serde_json prints them):

```json
{"mods": [{"about": "How full the disks are.", "digest": "sha256:<64 hex>", "icon": "disk", "id": "disk",
  "needs": ["python3"], "places": ["page", "home_strip", "widget"], "title": "Disk", "version": "1.0.0"}, ...]}
```

## Rules

1. Order: `plan-quotas`, `disk`, `git-work`, `system-load`. Each mod's first file is `mod.json`; its `name` equals the id.
2. Digest: `sha256:` + 64 lowercase hex of SHA-256 over the files sorted by name, each fed as: name bytes, a 0 byte, the length in decimal ASCII, a 0 byte, the content. Order of the input list does not matter; renaming a file or moving bytes between files changes it.
3. Title, version, icon and places come from the embedded `mod.json`; nothing is repeated by hand.
4. `tool/build-gallery.sh` writes the file; `tool/build-gallery.sh --check` writes nothing and exits 1 with `app/assets/gallery.json is out of date: run tool/build-gallery.sh` when it differs. `tool/check.sh` runs the `--check`. A Rust test also compares the file with the catalogue, so CI (which runs `cargo test`, not check.sh) catches drift.
5. SHA-256 comes from the `sha2` crate, version `0.11`, already in `Cargo.lock` (the `agents` crate uses it); no new download.

## Steps

- [ ] 1. Add the drift test. At the END of `pocketd/crates/pocketd/tests/mods.rs`, append:

```rust
#[test]
fn the_phone_copy_of_the_gallery_matches_the_catalogue() {
    let home = tempfile::tempdir().unwrap();
    let out = pocketd(home.path(), &["mod", "gallery-json"]);
    assert!(out.status.success());
    let built: Value = serde_json::from_slice(&out.stdout).unwrap();
    let asset = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../app/assets/gallery.json");
    let shipped: Value = serde_json::from_str(&fs::read_to_string(&asset).unwrap()).unwrap();
    assert_eq!(
        built, shipped,
        "app/assets/gallery.json is out of date: run tool/build-gallery.sh"
    );
    let ids: Vec<&str> = built["mods"]
        .as_array()
        .unwrap()
        .iter()
        .map(|m| m["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["plan-quotas", "disk", "git-work", "system-load"]);
}
```

Run it; it must FAIL (`gallery-json` does not exist yet):

```sh
(cd pocketd && cargo test -p pocketd --test mods the_phone_copy) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
```

- [ ] 2. In `pocketd/crates/pocketd/Cargo.toml`, find `serde_json = "1"` under `[dependencies]` and add the line after it:

```toml
sha2 = "0.11"
```

- [ ] 3. Create `pocketd/crates/pocketd/src/gallery.rs` with exactly:

```rust
//! The gallery: mods that ship inside pocketd. Plan Quotas writes itself on every list
//! (`mods::ensure_bundled`); the others are written only when the phone asks, by id. No
//! path, argv or script content ever comes from the phone, and installing runs nothing.

use crate::mods;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

pub struct GalleryMod {
    pub id: &'static str,
    /// One line for the phone's gallery.
    pub about: &'static str,
    /// Programs it needs on the machine.
    pub needs: &'static [&'static str],
    /// (file name, content). The first is always `mod.json`.
    pub files: &'static [(&'static str, &'static str)],
}

pub const CATALOGUE: &[GalleryMod] = &[
    GalleryMod {
        id: "plan-quotas",
        about: "Plan limits and usage of the coding agents on the machine.",
        needs: &["python3"],
        files: &[
            (
                "mod.json",
                include_str!("../../../mods/plan-quotas/mod.json"),
            ),
            (
                "collect.py",
                include_str!("../../../mods/plan-quotas/collect.py"),
            ),
        ],
    },
    GalleryMod {
        id: "disk",
        about: "How full the disks are.",
        needs: &["python3"],
        files: &[
            ("mod.json", include_str!("../../../mods/disk/mod.json")),
            ("collect.py", include_str!("../../../mods/disk/collect.py")),
        ],
    },
    GalleryMod {
        id: "git-work",
        about: "Uncommitted and unpushed work in your git repositories.",
        needs: &["python3", "git"],
        files: &[
            ("mod.json", include_str!("../../../mods/git-work/mod.json")),
            (
                "collect.py",
                include_str!("../../../mods/git-work/collect.py"),
            ),
        ],
    },
    GalleryMod {
        id: "system-load",
        about: "Load, memory, temperatures and uptime.",
        needs: &["python3"],
        files: &[
            (
                "mod.json",
                include_str!("../../../mods/system-load/mod.json"),
            ),
            (
                "collect.py",
                include_str!("../../../mods/system-load/collect.py"),
            ),
        ],
    },
];

/// `sha256:<hex>` over the files sorted by name: name, NUL, length in decimal, NUL, bytes.
pub fn digest(files: &[(String, Vec<u8>)]) -> String {
    let mut sorted: Vec<&(String, Vec<u8>)> = files.iter().collect();
    sorted.sort_by(|a, b| a.0.cmp(&b.0));
    let mut h = Sha256::new();
    for (name, bytes) in sorted {
        h.update(name.as_bytes());
        h.update([0u8]);
        h.update(bytes.len().to_string().as_bytes());
        h.update([0u8]);
        h.update(bytes);
    }
    let out = h.finalize();
    format!(
        "sha256:{}",
        out.iter().map(|b| format!("{b:02x}")).collect::<String>()
    )
}

fn catalogue_digest(m: &GalleryMod) -> String {
    let files: Vec<(String, Vec<u8>)> = m
        .files
        .iter()
        .map(|(n, t)| (n.to_string(), t.as_bytes().to_vec()))
        .collect();
    digest(&files)
}

fn manifest(m: &GalleryMod) -> mods::Manifest {
    serde_json::from_str(m.files[0].1).expect("a gallery mod.json parses")
}

/// What `pocketd mod gallery-json` prints: the phone's offline copy of the catalogue.
pub fn catalogue_json() -> Value {
    let list: Vec<Value> = CATALOGUE
        .iter()
        .map(|m| {
            let man = manifest(m);
            json!({"id": m.id, "title": man.title, "version": man.version,
                "icon": man.icon, "places": man.places, "about": m.about,
                "needs": m.needs, "digest": catalogue_digest(m)})
        })
        .collect();
    json!({ "mods": list })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_gallery_mod_json_parses_and_names_its_folder() {
        for m in CATALOGUE {
            assert_eq!(m.files[0].0, "mod.json", "{}", m.id);
            let v: Value = serde_json::from_str(m.files[0].1).unwrap();
            assert_eq!(v["name"], m.id);
            let _ = manifest(m);
        }
    }

    #[test]
    fn the_digest_ignores_order_but_not_names_or_bytes() {
        let a = vec![
            ("a".to_string(), b"1".to_vec()),
            ("b".to_string(), b"2".to_vec()),
        ];
        let b = vec![
            ("b".to_string(), b"2".to_vec()),
            ("a".to_string(), b"1".to_vec()),
        ];
        assert_eq!(digest(&a), digest(&b));
        let renamed = vec![
            ("a".to_string(), b"1".to_vec()),
            ("c".to_string(), b"2".to_vec()),
        ];
        assert_ne!(digest(&a), digest(&renamed));
        // A length prefix keeps "ab"+"c" apart from "a"+"bc".
        let x = vec![
            ("f".to_string(), b"ab".to_vec()),
            ("g".to_string(), b"c".to_vec()),
        ];
        let y = vec![
            ("f".to_string(), b"a".to_vec()),
            ("g".to_string(), b"bc".to_vec()),
        ];
        assert_ne!(digest(&x), digest(&y));
        assert!(digest(&a).starts_with("sha256:"));
        assert_eq!(digest(&a).len(), 7 + 64);
    }
}
```

The unit tests at its end check rule 1 and rule 2 (`the_digest_ignores_order_but_not_names_or_bytes`).

- [ ] 4. In `pocketd/crates/pocketd/src/main.rs`:

  a. Find `mod fs;` (first line) and add after it:

```rust
mod gallery;
```

  b. In `enum ModCommand`, after the `New { ... },` variant that plan 10 added, add:

```rust
    /// Print the gallery catalogue as JSON, for tool/build-gallery.sh.
    #[command(hide = true)]
    GalleryJson,
```

  c. In `fn main`, after the arm that plan 10 added:

```rust
        Command::Mod {
            command: ModCommand::New { name },
        } => std::process::exit(mods::new_cli(&name)),
```

add:

```rust
        Command::Mod {
            command: ModCommand::GalleryJson,
        } => println!(
            "{}",
            serde_json::to_string_pretty(&gallery::catalogue_json()).expect("json")
        ),
```

Check: `(cd pocketd && cargo build -p pocketd && cargo test -p pocketd --bin pocketd gallery)`. Expected: `2 passed`.

- [ ] 5. Create `tool/build-gallery.sh` with exactly:

```bash
#!/usr/bin/env bash
# Writes app/assets/gallery.json, the phone's offline copy of pocketd's mod gallery
# (pocketd/crates/pocketd/src/gallery.rs). With --check it writes nothing and exits 1
# when the file is out of date.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/app/assets/gallery.json"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
(cd "$root/pocketd" && cargo run -q -p pocketd -- mod gallery-json) >"$tmp"
if [ "${1:-}" = "--check" ]; then
  if ! cmp -s "$tmp" "$out"; then
    echo "app/assets/gallery.json is out of date: run tool/build-gallery.sh" >&2
    exit 1
  fi
  exit 0
fi
cp "$tmp" "$out"
```

Make it executable and run it:

```sh
chmod 755 tool/build-gallery.sh
tool/build-gallery.sh
tool/build-gallery.sh --check && echo 'in date'
python3 -c "import json; print([m['id'] for m in json.load(open('app/assets/gallery.json'))['mods']])"
```

Expected: `in date`, then `['plan-quotas', 'disk', 'git-work', 'system-load']`. Never edit `app/assets/gallery.json` by hand; run the script again.

- [ ] 6. In `app/pubspec.yaml`, find:

```yaml
    - assets/logos/
```

(under `flutter:` → `assets:`) and add after it, at the same indentation:

```yaml
    - assets/gallery.json
```

- [ ] 7. In `tool/check.sh`, find:

```bash
cargo test

cd "$root/app"
```

Replace with:

```bash
cargo test
"$root/tool/build-gallery.sh" --check

cd "$root/app"
```

- [ ] 8. Run the tests and lint:

```sh
(cd pocketd && cargo test -p pocketd --test mods && cargo test -p pocketd --bin pocketd gallery)
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

Expected: `17 passed` for `mods`, `2 passed` for the unit tests, clippy clean. If clippy says something in `gallery.rs` is never used, a block was not pasted whole (every item is used by `catalogue_json`). Never add `#[allow(...)]`.

## Tests and the rule each covers

| Test | Rules |
|---|---|
| `every_gallery_mod_json_parses_and_names_its_folder` (unit, gallery.rs) | 1, 3 |
| `the_digest_ignores_order_but_not_names_or_bytes` (unit: same digest for both orders; a renamed file differs; `ab`+`c` differs from `a`+`bc`; 71 characters) | 2 |
| `the_phone_copy_of_the_gallery_matches_the_catalogue` (tests/mods.rs: the file equals `pocketd mod gallery-json`; ids in order) | 1, 4 |
| `tool/build-gallery.sh --check` after a fresh write says in date; on a changed file exits 1 (checked by hand while writing this plan) | 4 |

Run against a copy of the repository with exactly these blocks: all pass, clippy clean; `--check` on a file holding `{}` printed the message and exited 1.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --test mods)
(cd pocketd && cargo test -p pocketd --bin pocketd gallery)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
tool/build-gallery.sh --check
test -x tool/build-gallery.sh
grep -q 'build-gallery.sh" --check' tool/check.sh
grep -q '    - assets/gallery.json' app/pubspec.yaml
grep -q '^sha2 = "0.11"' pocketd/crates/pocketd/Cargo.toml
grep -q 'pub fn catalogue_json() -> Value' pocketd/crates/pocketd/src/gallery.rs
python3 -c "import json; ids=[m['id'] for m in json.load(open('app/assets/gallery.json'))['mods']]; assert ids==['plan-quotas','disk','git-work','system-load'], ids"
echo 'plan 15 ok'
```
