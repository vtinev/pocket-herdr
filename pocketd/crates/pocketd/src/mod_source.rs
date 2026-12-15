//! Mods from a git repository, for `pocketd mod add <url>` and the phone's `mods.fetch` and
//! `mods.install`. Fetching never runs anything from the repository: git runs by argv with
//! hooks, templates, credential helpers and every transport but https switched off, and
//! the result is checked before anything is published.

use crate::mods::MODS_ERROR;
use crate::wire_io::RpcError;
use serde_json::json;
use std::ffi::OsString;
use std::path::Path;

/// Where a mod is fetched from. Outside tests only an https URL exists.
#[derive(Debug, Clone, PartialEq)]
pub enum Source {
    Https(String),
    /// A repository on this disk, cloned through `file://`. Tests only.
    #[cfg(test)]
    Local(std::path::PathBuf),
}

impl Source {
    /// The text recorded as the mod's origin.
    pub fn url(&self) -> String {
        match self {
            Source::Https(u) => u.clone(),
            #[cfg(test)]
            Source::Local(p) => format!("file://{}", p.display()),
        }
    }
}

fn error(kind: &str, message: impl Into<String>) -> RpcError {
    RpcError::new(MODS_ERROR, message).with_data(json!({"kind": kind}))
}

/// Accept only `https://<host>/<path>` whose host and path hold ASCII letters, digits, `.`,
/// `_`, `~`, `-` (and `/` in the path). Everything else is refused before any program runs.
pub fn parse_url(url: &str) -> Result<Source, RpcError> {
    let bad = |why: &str| error("bad_url", format!("not a URL pocketd accepts: {why}"));
    if url.len() > 512 {
        return Err(bad("longer than 512 characters"));
    }
    let Some(rest) = url.strip_prefix("https://") else {
        return Err(bad("it must start with https://"));
    };
    let Some((host, path)) = rest.split_once('/') else {
        return Err(bad("it needs a path after the host"));
    };
    let plain = |c: char| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '~' | '-');
    if host.is_empty() || !host.chars().all(plain) {
        return Err(bad(
            "the host may hold only letters, digits, '.', '_', '~' and '-'",
        ));
    }
    if host.starts_with('-') || host.starts_with('.') {
        return Err(bad("the host must start with a letter or digit"));
    }
    if path.is_empty() || !path.chars().all(|c| plain(c) || c == '/') {
        return Err(bad(
            "the path may hold only letters, digits, '.', '_', '~', '-' and '/'",
        ));
    }
    for part in path.split('/') {
        if part.starts_with('-') || part == "." || part == ".." {
            return Err(bad("a part of the path starts with '-' or is '.' or '..'"));
        }
    }
    Ok(Source::Https(url.to_string()))
}

/// The argv after `git` for cloning `source` into `dest`.
pub fn clone_args(source: &Source, dest: &Path) -> Vec<OsString> {
    let mut args: Vec<OsString> = Vec::new();
    for c in [
        "protocol.allow=never",
        "protocol.https.allow=always",
        "core.hooksPath=/dev/null",
        "credential.helper=",
    ] {
        args.push("-c".into());
        args.push(c.into());
    }
    #[cfg(test)]
    if matches!(source, Source::Local(_)) {
        args.push("-c".into());
        args.push("protocol.file.allow=always".into());
    }
    for a in [
        "clone",
        "--depth",
        "1",
        "--no-tags",
        "--single-branch",
        "--no-recurse-submodules",
        "--template=",
        "--",
    ] {
        args.push(a.into());
    }
    args.push(source.url().into());
    args.push(dest.as_os_str().to_owned());
    args
}

/// A stage id is 16 lowercase hex digits.
pub fn valid_stage(id: &str) -> bool {
    id.len() == 16 && id.chars().all(|c| matches!(c, '0'..='9' | 'a'..='f'))
}

/// A mod name from git: 1 to 64 ASCII letters, digits, `-`, `_` or `.`, starting with a
/// letter or digit.
pub fn valid_source_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 64
        && name
            .chars()
            .next()
            .is_some_and(|c| c.is_ascii_alphanumeric())
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn kind(e: &RpcError) -> String {
        e.data.as_ref().unwrap()["kind"]
            .as_str()
            .unwrap()
            .to_string()
    }

    #[test]
    fn hostile_urls_are_refused() {
        for bad in [
            "ssh://git@github.com/a/b",
            "git://github.com/a/b",
            "file:///etc",
            "ext::sh -c touch% /tmp/x",
            "--upload-pack=touch /tmp/x",
            "https://github.com/a/b c",
            "https://github.com/a/b\nc",
            "https://-oProxyCommand=x/a",
            "https://.github.com/a",
            "https://user@github.com/a/b",
            "https://github.com:443/a/b",
            "https://github.com/a/b?x=1",
            "https://github.com/a/b#x",
            "https://github.com",
            "https://github.com/",
            "https://github.com/-a/b",
            "https://github.com/a/../b",
            "HTTPS://github.com/a/b",
            "",
        ] {
            let e = parse_url(bad).expect_err(bad);
            assert_eq!(kind(&e), "bad_url", "{bad:?}");
        }
        for good in [
            "https://github.com/someone/disk-mod",
            "https://gitlab.example.org/group/sub/mod.git",
            "https://git.sr.ht/~someone/mod",
        ] {
            assert_eq!(parse_url(good).unwrap(), Source::Https(good.into()));
        }
    }

    #[test]
    fn the_clone_is_hardened() {
        let args = clone_args(
            &Source::Https("https://github.com/a/b".into()),
            Path::new("/s/x"),
        );
        let want = [
            "-c",
            "protocol.allow=never",
            "-c",
            "protocol.https.allow=always",
            "-c",
            "core.hooksPath=/dev/null",
            "-c",
            "credential.helper=",
            "clone",
            "--depth",
            "1",
            "--no-tags",
            "--single-branch",
            "--no-recurse-submodules",
            "--template=",
            "--",
            "https://github.com/a/b",
            "/s/x",
        ];
        assert_eq!(args, want.map(OsString::from));
    }

    #[test]
    fn names_from_git_are_plain() {
        for ok in ["disk", "git-work", "a_b.c", "x1"] {
            assert!(valid_source_name(ok), "{ok}");
        }
        for bad in ["", ".x", "-x", "a/b", "a b", "é", &"a".repeat(65)] {
            assert!(!valid_source_name(bad), "{bad:?}");
        }
        assert!(valid_stage("0123456789abcdef"));
        for bad in [
            "0123456789ABCDEF",
            "0123",
            "../../etc/passwd",
            "0123456789abcdeg",
        ] {
            assert!(!valid_stage(bad), "{bad}");
        }
    }
}
