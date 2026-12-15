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
