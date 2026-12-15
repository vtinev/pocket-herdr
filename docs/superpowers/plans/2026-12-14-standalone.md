# 5. Standalone sessions

Build on release 2 backend contracts. R = pocketd/crates/pocketd/src, D = app/lib/data, U = app/lib/ui. Linux and WSL first. Explicitly document that SSH disconnect, host logout and machine reboot have different persistence guarantees.

## 1. Prove process lifetime first

- [ ] Create pocketd/crates/pocketd/tests/standalone.rs with private runtime directory and labelled child processes. Start a supervisor, launch one scratch PTY, disconnect the client, reconnect from a second client and assert session identity and output remain. Await readiness and child events. Keep process handles, clean up only owned children. Simulate unavailable runtime dir, duplicate startup, malformed frames and supervisor crash.
- [ ] Add a supervisor subcommand in R/main.rs and R/supervisor.rs. Keep SSH serve short-lived. Use a user-private runtime directory, ownership checks, a single-instance lock and a local Unix socket with same-UID peer verification. Version the protocol. Cap frames and queues. Reject wrong versions without disturbing live sessions. No TCP listener.
- [ ] Add R/backend/standalone.rs implementing list, read, launch and write via local RPC. Scope IDs to supervisor generation and child token. Ignore external sessions. Keep initial capability set empty until each operation passes tests. Use an explicit startup action and report missing supervisor without impairing other backends.
- [ ] Verify on Linux and WSL after the last SSH connection closes. If logout reaps the process, offer an explicit user-service setup where supported and document limitations elsewhere. Do not silently change login settings or promise reboot recovery.

## 2. PTY implementation

- [ ] In pocketd/crates/pocketd/Cargo.toml and pocketd/Cargo.lock add reviewed PTY and terminal emulation dependencies after testing both supported Linux build targets with tool/build-pocketd.sh. Implement R/pty.rs. Spawn argv directly with explicit cwd, minimal inherited descriptors and validated environment. Start with fixed dimensions announced to the phone. Keep a bounded rendered screen and scrollback, drain output without viewers, and never persist raw scrollback by default.
- [ ] Test ANSI redraw, split UTF-8, output flood, slow readers, EOF, exit codes, two agents in one folder and literal shell metacharacters. Compare prompt rendering with captured agent fixtures. Do not expose quick answers until docs/answering.md invariants hold. Never treat a generic process exit as task success.
- [ ] In R/start.rs and R/serve.rs map backend operations to validated run identities. Stop requires an explicit hold and a live match. Signal only the owned child with verified ownership, reap it and surface its outcome. Refuse normal supervisor shutdown while children are active. On crash report lost ownership and never adopt by PID alone. No automatic replay.
- [ ] Limit idle work to required PTY drainage and child lifecycle events. Stop phone subscriptions when unwatched. Test repeated connection churn for leaked readers, children and descriptors.

## 3. Phone and distribution

- [ ] Extend D/models/machine_profile.dart, D/services/installer.dart and U/machines/machine_form.dart with standalone as a backend choice. Keep existing hc and tmux selections intact. In U/new_agent/new_agent_view_model.dart and U/new_agent/new_agent_screen.dart show the selected owner, directory and agent argv before launch. Disable unsupported controls with reasons.
- [ ] Test in app/test/{installer,machine_form,new_agent,live_terminal}_test.dart. Cover absence of hc and tmux, stale owner after restart and duplicate launch after lost acknowledgment. Use a launch request ID and return the original result on retry within the same supervisor generation. Require reconciliation after generation changes.
- [ ] Document startup, update, resource limits, SSH logout, host restart and uninstall in README.md and SECURITY.md. Upgrading the companion must leave an active supervisor running until its sessions finish. Show version incompatibility and explicit restart instructions.
- [ ] Run (cd pocketd && cargo test -p pocketd --test standalone), (cd app && flutter test test/installer_test.dart test/machine_form_test.dart test/new_agent_test.dart test/live_terminal_test.dart) and tool/check.sh. Exercise all three backends on a phone and record results in docs/phone-test.md. Rollback by switching backend after explicitly resolving owned sessions.
