# 21b. Mods from git, part 2 of 4: the tests for the fetch

**Scope:** `pocketd/crates/pocketd/src/mod_source.rs`, inside `mod tests` only. Do not touch
anything else (never the code above `mod tests`: plan 21a wrote it). Do not commit.

Plan 21a wrote `fetch` and its helpers; this plan adds the tests that prove the rules in
`21a-mod-source-fetch-code.md` (section "Behaviour (rules)"). The tests run `git` on the machine
(only against repositories they create in a temporary folder, through `file://`; never the network).

**Prerequisites:** plan 21a done. Proof (must print `ok`):

```sh
grep -q 'pub async fn fetch(home: &Path, source: &Source)' pocketd/crates/pocketd/src/mod_source.rs && ! grep -q 'a_fetch_stages_and_publishes_nothing' pocketd/crates/pocketd/src/mod_source.rs && echo ok
```

## Steps

Copy every code block exactly as written: every helper and test, in this order, nothing added.

- [x] 1. **Add the tests.** In `mod_source.rs`, inside `mod tests`, directly below the
  line `    use super::*;` add the line:

```rust
    use std::os::unix::fs::PermissionsExt;
```

  Then add these helpers and tests at the end of `mod tests`, before its closing `}` (the last
  line of the file), after the test `names_from_git_are_plain`:

```rust
    /// Runs `git` in `dir` for a test's own repository, without the person's config.
    fn run_git(dir: &Path, args: &[&str]) {
        let ok = std::process::Command::new("git")
            .arg("-C")
            .arg(dir)
            .args(args)
            .env("GIT_CONFIG_GLOBAL", "/dev/null")
            .env("GIT_CONFIG_NOSYSTEM", "1")
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .unwrap()
            .success();
        assert!(ok, "git {args:?}");
    }

    fn manifest(name: &str) -> String {
        json!({"name": name, "title": "Disk", "version": "1.0.0",
            "collect": {"argv": ["python3", "./collect.py"]}, "places": ["page"]})
        .to_string()
    }

    /// A repository at `<tmp>/src` with `files` (path, text) in one commit.
    fn repo(tmp: &Path, files: &[(&str, &str)]) -> PathBuf {
        let src = tmp.join("src");
        std::fs::create_dir_all(&src).unwrap();
        run_git(&src, &["init", "-q"]);
        run_git(&src, &["config", "user.email", "t@example.com"]);
        run_git(&src, &["config", "user.name", "t"]);
        for (path, text) in files {
            let p = src.join(path);
            std::fs::create_dir_all(p.parent().unwrap()).unwrap();
            std::fs::write(p, text).unwrap();
        }
        commit(&src);
        src
    }

    fn commit(src: &Path) {
        run_git(src, &["add", "-A"]);
        run_git(src, &["commit", "-qm", "c"]);
    }

    fn head(src: &Path) -> String {
        let out = std::process::Command::new("git")
            .arg("-C")
            .arg(src)
            .args(["rev-parse", "HEAD"])
            .output()
            .unwrap();
        String::from_utf8(out.stdout).unwrap().trim().to_string()
    }

    /// How many stages are left in the staging folder.
    fn stages(home: &Path) -> usize {
        std::fs::read_dir(stage_root(home))
            .map(|r| r.count())
            .unwrap_or(0)
    }

    async fn refused(home: &Path, src: &Path, want: &str) {
        let e = fetch(home, &Source::Local(src.to_path_buf()))
            .await
            .expect_err("must be refused");
        assert_eq!(kind(&e), want, "{}", e.message);
        assert_eq!(stages(home), 0, "the stage is removed after a failure");
        assert!(!mods_dir(home).exists(), "nothing is published");
    }

    #[tokio::test]
    async fn a_fetch_stages_and_publishes_nothing() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(
            tmp.path(),
            &[
                ("mod.json", &manifest("disk")),
                ("collect.py", "print('{}')\n"),
            ],
        );
        let v = fetch(&home, &Source::Local(src.clone())).await.unwrap();
        assert_eq!(v["name"], "disk");
        assert_eq!(v["title"], "Disk");
        assert_eq!(v["version"], "1.0.0");
        assert_eq!(v["commit"], head(&src));
        assert_eq!(v["argv"], json!(["python3", "./collect.py"]));
        assert_eq!(
            v["files"],
            json!([{"path": "collect.py", "size": 12},
                {"path": "mod.json", "size": manifest("disk").len()}])
        );
        assert!(v.get("replaces").is_none());
        let stage = stage_root(&home).join(v["stage"].as_str().unwrap());
        assert!(!stage.join(".git").exists(), ".git is deleted");
        let origin = read_origin(&stage).unwrap();
        assert_eq!(origin["url"], format!("file://{}", src.display()));
        assert_eq!(origin["commit"], head(&src));
        assert_eq!(origin["digest"], digest(&stage).unwrap());
        assert!(
            !mods_dir(&home).join("disk").exists(),
            "nothing is published"
        );
        for dir in [
            stage_root(&home),
            home.join(".config/pocket-herdr/mods-work"),
        ] {
            let mode = std::fs::metadata(&dir).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o700, "{} is private", dir.display());
        }
    }

    #[tokio::test]
    async fn a_hook_in_the_repository_never_runs() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let marker = tmp.path().join("marker");
        let hook = format!("#!/bin/sh\ntouch '{}'\n", marker.display());
        let src = repo(
            tmp.path(),
            &[
                ("mod.json", &manifest("disk")),
                ("hooks/post-checkout", &hook),
            ],
        );
        // In the source repository's own hooks folder too.
        let own = src.join(".git/hooks/post-checkout");
        std::fs::write(&own, &hook).unwrap();
        std::fs::set_permissions(&own, std::fs::Permissions::from_mode(0o755)).unwrap();
        fetch(&home, &Source::Local(src.clone())).await.unwrap();
        // A template folder with that hook, as a hostile environment would set: the
        // hardened clone still runs nothing.
        let tpl = tmp.path().join("tpl/hooks");
        std::fs::create_dir_all(&tpl).unwrap();
        std::fs::write(tpl.join("post-checkout"), &hook).unwrap();
        std::fs::set_permissions(
            tpl.join("post-checkout"),
            std::fs::Permissions::from_mode(0o755),
        )
        .unwrap();
        let out = git()
            .args(clone_args(&Source::Local(src), &tmp.path().join("again")))
            .env("GIT_TEMPLATE_DIR", tmp.path().join("tpl"))
            .output()
            .await
            .unwrap();
        assert!(out.status.success());
        assert!(!marker.exists(), "no hook ran");
    }

    #[tokio::test]
    async fn too_many_files_are_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let m = manifest("disk");
        let names: Vec<String> = (0..MAX_FILES).map(|i| format!("f/{i}")).collect();
        let mut files: Vec<(&str, &str)> = vec![("mod.json", &m)];
        files.extend(names.iter().map(|n| (n.as_str(), "x")));
        refused(&home, &repo(tmp.path(), &files), "too_big").await;
    }

    #[tokio::test]
    async fn two_hundred_files_are_fine() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let m = manifest("disk");
        let names: Vec<String> = (0..MAX_FILES - 1).map(|i| format!("f/{i}")).collect();
        let mut files: Vec<(&str, &str)> = vec![("mod.json", &m)];
        files.extend(names.iter().map(|n| (n.as_str(), "x")));
        let v = fetch(&home, &Source::Local(repo(tmp.path(), &files)))
            .await
            .unwrap();
        assert_eq!(v["files"].as_array().unwrap().len(), MAX_FILES);
    }

    #[tokio::test]
    async fn more_than_5_mib_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let big = "x".repeat(MAX_BYTES as usize);
        let src = repo(
            tmp.path(),
            &[("mod.json", &manifest("disk")), ("big", &big)],
        );
        refused(&home, &src, "too_big").await;
    }

    #[tokio::test]
    async fn a_symlink_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(tmp.path(), &[("mod.json", &manifest("disk"))]);
        std::os::unix::fs::symlink("/etc/passwd", src.join("collect.py")).unwrap();
        commit(&src);
        refused(&home, &src, "symlink").await;
    }

    #[tokio::test]
    async fn a_submodule_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(
            tmp.path(),
            &[
                ("mod.json", &manifest("disk")),
                (
                    ".gitmodules",
                    "[submodule \"sub\"]\n\tpath = sub\n\turl = https://example.com/x\n",
                ),
            ],
        );
        let id = head(&src);
        run_git(
            &src,
            &[
                "update-index",
                "--add",
                "--cacheinfo",
                &format!("160000,{id},sub"),
            ],
        );
        run_git(&src, &["commit", "-qm", "sub"]);
        refused(&home, &src, "submodule").await;
    }

    #[tokio::test]
    async fn a_bad_mod_json_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(tmp.path(), &[("mod.json", &manifest("../evil"))]);
        refused(&home, &src, "bad_mod").await;
        let tmp = tempfile::tempdir().unwrap();
        let src = repo(tmp.path(), &[("README.md", "no mod here")]);
        refused(&home, &src, "bad_mod").await;
    }

    #[tokio::test]
    async fn a_name_already_taken_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let mine = mods_dir(&home).join("disk");
        std::fs::create_dir_all(&mine).unwrap();
        std::fs::write(mine.join("mod.json"), manifest("disk")).unwrap();
        let src = repo(tmp.path(), &[("mod.json", &manifest("disk"))]);
        let e = fetch(&home, &Source::Local(src)).await.unwrap_err();
        assert_eq!(kind(&e), "name_taken", "{}", e.message);
        assert_eq!(stages(&home), 0);
        assert_eq!(
            std::fs::read_to_string(mine.join("mod.json")).unwrap(),
            manifest("disk"),
            "the person's own mod is untouched"
        );
    }
```

  Check that it compiles: `(cd pocketd && cargo test -p pocketd --bin pocketd mod_source --no-run)`.

- [x] 2. **Run them.** Must print `test result: ok. 12 passed`:

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep 'test result')
```

  The code is already right (plan 21a). If a test fails, compare the test with the block above
  character by character. Never change the code above `mod tests`, never loosen an assertion. If
  it still fails, stop and say which test and why.

- [x] 3. **Format and lint.** `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy -p pocketd --all-targets -- -D warnings -A dead_code)` must print
  no `warning` or `error`. Never add `#[allow(...)]`.

## Final check

```sh
set -e
cd pocketd
cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep -q 'test result: ok. 12 passed'
cargo fmt --check
cargo clippy -p pocketd --all-targets -- -D warnings -A dead_code
grep -q 'async fn a_hook_in_the_repository_never_runs' crates/pocketd/src/mod_source.rs
grep -q 'async fn a_name_already_taken_is_refused' crates/pocketd/src/mod_source.rs
! grep -q 'allow(dead_code)' crates/pocketd/src/mod_source.rs
echo "plan 21b ok"
```
