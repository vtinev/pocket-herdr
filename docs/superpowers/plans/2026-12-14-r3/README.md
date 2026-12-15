# Release 3: execution plans

Decided plan: `../2026-12-14-previews-gallery.md`. Names shared between plans: `00-contracts.md`.
Release 3 does not depend on release 1 code. Run each plan with `llm-exec <plan>` from the repo
root, one per fresh session, in the order below, and review each diff before the next.
A (preview) and B (mods) are independent of each other; inside each, keep the order.

## A. Web preview

| # | Plan | Needs |
|---|---|---|
| 1 | `01-preview-ports.md` | |
| 2 | `02a-preview-tunnel.md` | |
| 3 | `02b-preview-ssh-worker.md` | 02a |
| 4 | `03a-preview-controller.md` | 02b |
| 5 | `03b-preview-keep-alive.md` | 03a |
| 6 | `04a-preview-ports-client.md` | 02a |
| 7 | `04b-preview-sheet.md` | 03a, 04a |
| 8 | `04c-preview-in-chat.md` | 03b, 04b |
| 9 | `05-preview-docs.md` | 04c |

Phone only (owner): the Close button in the keep-alive notification, forwarding through a jump
host, hot reload over WebSocket, Back returning to the chat.

## B. Mods

| # | Plan | Needs |
|---|---|---|
| 1 | `10-mod-new.md` | |
| 2 | `11-widget-model.md` | |
| 3 | `12-widget-feed.md` | 11 |
| 4 | `13-widget-android.md` | 12 |
| 5 | `14-gallery-mods.md` | 10 |
| 6 | `15-gallery-catalogue.md` | 14 |
| 7 | `16a-gallery-install-code.md` | 15 |
| 7b | `16b-gallery-install-tests.md` | 16a |
| 8 | `17-gallery-remove.md` | 16b |
| 9 | `20-mod-source-url.md` | |
| 10 | `21-mod-source-fetch.md` | 20 |
| 11 | `22-mod-source-install.md` | 21 |
| 12 | `23-mods-fetch-install-rpc-cli.md` | 22 |
| 13 | `24-mods-switch-per-digest.md` | |
| 14 | `25-mods-install-client.md` | 24 |
| 15 | `26-gallery-page.md` | 25, 17 |
| 16 | `27-add-from-git-url.md` | 26 |
| 17 | `28-mods-docs.md` | 23, 27, 13 |

Phone only (owner): each widget layout at the smallest and largest size and with large text.

## Found while writing these plans

- A Chrome tab needs a `<queries>` entry for Custom Tabs in the manifest, or Android 11+ always falls back to the browser app (plan 05).
- The idle close counts open connections too, so a page held on one WebSocket is not closed after 10 minutes.
- Plan Quotas shows in the gallery but cannot be installed or removed there; it keeps writing itself as today.
- Stages fetched from git are removed after an hour, not on the next list, so the phone's regular list does not delete a stage about to be installed.
- The Disk example in `docs/MODS.md` reads `shutil.disk_usage` in the wrong order and can show over 100%; plan 28 fixes it.
- Gallery installs and git installs use different locks; same-name races are caught only by the final rename. A shared lock is a possible follow-up.
