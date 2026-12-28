# Code review: CoPilot installer and package server

Reviewed 2026-12-27 at `47b56978ed69` (`master`). The first read covered deployment, CI, documents, most of
the server, and the installer's download, install and uninstall path. The wizard, the zip reader,
the i18n code and the PowerShell tests were read on 2026-12-28.

`DESIGN-REVIEW.md` is the earlier, larger review. This file adds what it did not cover and repeats
its open items only where they affect a release.

## How to work with this file

1. Take the highest open finding. Check it still applies at the current commit.
2. Reproduce it with a failing test or command before changing anything. If it does not reproduce,
   set it to **Rejected** and say why.
3. Fix one finding per commit. Follow `CLAUDE.md` and the verification bars in `requirements.md`.
4. Update the Status column and add a line to the log at the end.
5. A **Lead** is unconfirmed. Turn it into a finding or reject it. Never fix it as it stands.
6. When a fix changes what a user sees or how the operator works, stop and ask first.

**Stack rule.** Rust, Win32, WinHTTP, axum and libSQL stay. Replace a dependency only if it no
longer does its job or has lost support, and the replacement removes more code than it adds
without swapping a library for custom code.

**This repository is public.** Keep real hostnames, addresses, ports and account names out of this
file. Findings about the host belong in the VPS repository.

## Findings

Evidence: **Reproduced** means it was run in a sandbox with stubbed `podman` and `systemctl`.
**Read** means it comes from the code or documents only.

| ID | Severity | Finding | Evidence | Status |
|---|---|---|---|---|
| CR-01 | High | `pacenotes-update` does not roll back when the new container fails to start | Reproduced | Fixed; to confirm on a host |
| CR-02 | Medium | `pacenotes-update` has CRLF endings in a Windows checkout and fails if copied from there | Reproduced | Fixed |
| CR-03 | Medium | Nothing backs up `auth.db` or the packages | Read, open as S9 in `TASKS.md` | Fixed here; schedule is in the VPS repository |
| CR-04 | Medium | The server container has no hardening | Read | Fixed, confirmed in CI; the unit can go to the host now |
| CR-05 | Medium | The updater's health check cannot see a server with nothing to serve | Read, `DESIGN-REVIEW.md` S6 | Fixed, `/ready` answers on the host; the unit can go there now |
| CR-06 | Medium | Build inputs float | Read, open as O2 in `TASKS.md` | Fixed, confirmed in CI |
| CR-07 | Low | Documents contradict the code or each other | Read | Fixed |
| CR-08 | Low | Conflict reports are never deleted | Read | Fixed |
| CR-09 | Medium | Minting a key is not atomic, and admin commands decode rows less strictly than login | Reproduced | Fixed |
| CR-10 | High | A connection lost during a deploy leaves `:current` on an unchecked image | Reproduced | Fixed; to confirm on a host |
| CR-11 | Medium | `pacenotes-update` reports success when the unit runs a different image | Reproduced | Fixed; to confirm on a host |
| CR-12 | High | Going back from the questions and downloading again locks the wizard | Reproduced | Fixed |
| CR-13 | Low | A wizard test fails on a correctly drawn screen | Reproduced | Fixed |
| CR-14 | Medium | A package can overwrite the installer’s own records in `.pacenotes\` | Reproduced | Fixed |
| CR-15 | Medium | Choosing another game folder keeps the previous folder’s selection | Reproduced | Fixed |
| CR-16 | Medium | A route taken right after typing uses the previous folder | Reproduced | Fixed |
| CR-17 | Medium | Dependencies with published advisories | Reproduced with `cargo audit` | Fixed; `libsql`’s remote client accepted by the maintainer |
| CR-18 | Low | libSQL closes a database connection twice | Reproduced | Fixed |

### CR-01: no rollback when the unit fails to start

`deploy/pacenotes-update:119` calls `restart` on its own line under `set -e`. If `systemctl`
returns an error, the script exits there. `:current` already points at the broken image, so every
later restart uses it too. Rollback works only when the container starts and then stays unhealthy.

The unit also allows three starts an hour (`pacenotes.container:20-21`). A crashing release can use
them up, and systemd then refuses the rollback restart.

This change passed both cases in the sandbox:

```diff
 restart() {
+    systemctl --user reset-failed "$unit" 2> /dev/null || true
     systemctl --user restart "$unit"
 }
@@ after tagging :current
-restart
-
-if wait_healthy; then
+if restart && wait_healthy; then
@@ in the rollback
-restart
-if wait_healthy; then
+if restart && wait_healthy; then
     fail "rolled back; the previous image is running again"
```

- The failure message still says "did not become healthy within 90s" when the unit never started.
  Word the two cases differently.
- **Done when:** a test in `ci.yml` covers a good release, an unhealthy one, one that fails to
  start, and a first install that fails. Dashboard's `backend/deploy/test-update.sh` stubs `podman`
  and `systemctl` the same way and is a good model.
- **Then confirm** both failure cases once on a real host.

### CR-02: line endings

`.gitattributes` covers `*.sh` and `schemas/*.toml`. `pacenotes-update` has no extension, so a
Windows checkout gives it CRLF. Run from such a copy it stops with
`set: pipefail: invalid option name`. The `.container` and `.env` files are affected too, and
Podman keeps a trailing carriage return as part of an environment value.

- **Fix:** add `* text=auto eol=lf` above the existing rules, mark binary files, keep the
  `schemas/*.toml -text` rule last, then run `git add --renormalize .`.
- **Done when:** `git ls-files --eol deploy` shows `w/lf` for every file on Windows, and the schema
  hashes are unchanged.

### CR-03: backup

`auth.db` cannot be recreated, and the packages and sidecars have no other copy.

- **Fix:** define what is copied, how often and to where. Use `sqlite3 auth.db ".backup …"` or stop
  the service first, because the database runs in WAL mode.
- **Done when:** a restore into an empty data directory serves the catalogue and accepts an
  existing key. The schedule itself belongs in the VPS repository.

### CR-04: container hardening

`pacenotes.container` sets none of `ReadOnly=`, `NoNewPrivileges=` or `DropCapability=`, and
`Containerfile` sets no `USER`, so the server runs as root inside the rootless namespace.

- **Fix:** try `ReadOnly=true`, `NoNewPrivileges=true` and `DropCapability=all`. Only `/data` needs
  to be writable.
- **Done when:** publishing, a protected download, a conflict report and `token mint` all work with
  the options set.

### CR-05: health check

`GET /health` always answers `ok` (`server/src/routes.rs:36`). `entrypoint.sh` starts the server even
when `manifest gen` fails, so a release that breaks publishing passes the check and stays live. The
previous manifest is still served, which limits the harm.

- **Fix:** add the readiness endpoint planned under S6 and point `HealthCmd=` at it. Decide what
  "ready" means on a new, empty server first.

### CR-06: build inputs

- GitHub Actions are pinned by major version in all four workflows. The other two projects pin by
  commit.
- `ci.yml:45` downloads and runs a script through `bash <(curl …)`. `docs.yml` downloads D2 and
  mdBook without a checksum.
- The Rust toolchain is `stable`, and the base images are tags. A new compiler can fail
  `-D warnings` or move the size gate without a commit here.
- **Done when:** each input has a fixed version or digest, and one documented step updates them.

### CR-07: documents

| Where | Problem |
|---|---|
| `deploy/README.md:23` | The code block is never closed, so later headings and blocks render wrongly |
| `deploy/README.md:426-428` | Says downloads can return 403. Line 487 and `CLAUDE.md` say there is no 403, which matches the code |
| `CLAUDE.md:179` | Describes `legacy/` as part of the repository. `.gitignore:14` ignores it and no file in it is tracked |
| `TASKS.md`, O2 | "Bind Caddy's plain-HTTP block to loopback, or remove it" is still open. The block is safe only with socket activation, and the snippet does not say so |

The tracked Markdown is 364 KB against 629 KB of source. `CHANGELOG.md` (71 KB) and
`DESIGN-REVIEW.md` (58 KB) are the largest. Propose moving finished history to an archive; do not
delete it without asking.

### CR-08: conflict reports

`server/src/reports/report_log.rs:48` appends one file a day and nothing removes old ones. The limits
allow 600 reports an hour of up to 8 KiB, about 112 MiB a day at worst. `manifest gen` reads only the
last 30 days.

- **Fix:** delete files older than the window that is read, during `manifest gen`.

### CR-09: credentials

- `admin::mint` (`server/src/admin.rs:62`) inserts the key and each grant separately. If a grant
  fails, the key stays in the database but is never shown to anyone. Use one transaction.
- `admin::list` uses `row.get(…).unwrap_or_default()`. `auth/token_lookup.rs` avoids exactly this,
  because a bad `revoked` value then reads as "not revoked" and the typed call can panic.
- `resolve_hash` passes its input to `LIKE`, so `%`, `_` or an empty string match as wildcards. With a
  single stored key, `token revoke %` revokes it. Require hex characters and a minimum length.
- Found while fixing it: a raw `pcn_…` key skipped the lookup, so `token revoke` with a mistyped key
  printed "revoked" and changed nothing.

### CR-10: a lost connection leaves an unchecked image

Was a lead. When the SSH connection drops, the script's next `echo` kills it (SIGPIPE). If that is
before the rollback, `:current` stays on an image that never passed its check.

- **Fix:** from the moment `:current` moves until the new image is accepted, leaving for any reason
  rolls back, and the rollback itself ignores signals.

### CR-11: a healthy container is not proof the release runs

Was a lead. `wait_healthy` asks only whether the container named `pacenotes` is healthy. If the unit
runs another image, because its `Image=` differs or a restart changed nothing, the script still
reports "running and healthy".

- **Fix:** compare the running container's image ID with the one deployed, and treat a difference
  as a failed deploy.

### CR-12: going back from the questions locks the wizard

Found while reading the installer. Download/Update, Download, then **Back** on scene 5 and
**Download** again opens scene 4b, which does nothing, because it had already run once. Next, Back
and Cancel are all disabled there, and Esc does nothing: the user can only kill the process.
`DESIGN.md` promises that the next selection runs a transfer of its own.

- **Fix:** each selection sent on from scene 4 starts a new transfer. Cancel, which stayed disabled
  on scene 5 after a transfer, is offered there again.

### CR-13: a wizard test that fails on a correct screen

`Test-WizardDownload.ps1` reported "a partial box, not a blank space" as failed on the baseline
run. A picture of the tree shows the box drawn correctly. The check counted pixels dark in every
channel, and Windows 11 fills the partial box with a blue whose blue channel is bright, so it saw 1.

- **Fix:** count a pixel when any channel is low. A blank space still counts zero.

### CR-14: a package can write into `.pacenotes\`

A package entry such as `.pacenotes/restore/<date>/ledger.json` was accepted and extracted. That
folder holds the ledger, the restore points and the cache index, which decide what a later
uninstall or restore deletes and overwrites, and nothing checks the paths read back from them. A
package could plant a restore point there, or an operator could ship their own by zipping a game
folder that has one. The design says a compromised server gains no such behaviour.

- **Fix:** a package with an entry in that folder is refused as a whole, like one that would write
  outside the game folder. The folder's NTFS short name (`PACENO~1`) is refused too.

### CR-15: another game folder keeps the previous folder's selection

Pick a folder, open Download/Update, go back and pick another folder: scene 4 still showed the tree
built for the first one, with its ticks, its "installed" and "downloaded" labels and, if the game
differed, the other game's packages. Pressing Download then installed the first folder's selection
into the second and fetched only what the first had not cached.

- **Fix:** changing the folder or the game drops the tree and the picks, and scene 4 fetches again.

### CR-16: a folder typed and used at once is ignored

Scene 3 looks at the typed folder 400 ms after the last key. Enter, or a click on a route, inside
that time used the folder from before: the previous one, or "no game found" for a valid path.

- **Fix:** taking a route looks at the folder first when that is still due.

### CR-17: dependencies with published advisories

`cargo audit` on the baseline: 13 vulnerabilities in the workspace and 3 in the installer, plus
unsound and yanked versions. None is a known way into this server or installer.

- **Fixed:** `serde`, `serde_json`, `tokio`, `url`, `webpki-roots`, `rustix`, `pin-project-lite`
  and `yoke-derive` updated. The installer's audit is clean.
- **Accepted by the maintainer:** 8 vulnerabilities and one unmaintained crate, all in the old
  `rustls` 0.22 and `h2` 0.3 that `libsql` uses to reach a *remote* database. A server with a local
  `auth.db` compiles that code and never runs it. `libsql` 0.10.0 (CR-18) still brings the
  same versions, so upgrading did not help. The remote client stays, so that
  moving to Turso is only a change of `--db-url`. Look at these again before making that move.

### CR-18: libSQL closes a database connection twice

Under load, the `conflict_reports` tests crashed in 2 of 720 runs, and the three stack traces taken end
in the second close. `libsql` 0.6.0 closes the handle in two nested `Drop`s. The second one reads freed
memory and can hit another open connection, which then fails with "API misuse".

The server and its commands open one connection each, so there it happens only at exit; 300 runs
of `token list` did not crash.

- **Fix:** `libsql` 0.10.0, the first release that clears the handle after closing it. Versions up to 0.9.30
  that were checked do not. Both versions read a database the other has written to, so a rollback works.
- **Test:** `server/tests/database_connections.rs` fails in 11 of 25 runs with 0.6.0 and in none with
  0.10.0.

## Leads to check

- [x] Rejected: the host's setting matches its network. `PACENOTES_TRUSTED_PROXIES=10.0.0.0/24` must match the host's real Podman subnet. If it does
      not, all clients share one report limit. On the host, for the network the unit joins:
      `podman network inspect <network> --format '{{range .Subnets}}{{.Subnet}}{{end}}'`.
- [x] Rejected: SELinux is off on the host, so `:Z` does nothing there. `:Z` on the data volume relabels every file at each start. Measure it with the real packages:
      `podman info --format '{{.Host.Security.SELinuxEnabled}}'` on the host first. `false` means `:Z`
      does nothing there and the lead can be rejected; `true` means timing a restart with and without it.

## Settled, do not reopen

- The access key is on the elevated process's command line (`installer/src/elevation.rs:17`). The
  maintainer accepted this for a seamless restart.
- The installer stays outside the Cargo workspace.

## What is solid

- Names and directories are lookup keys on both sides, never path fragments.
- Downloads are hashed while streaming and enter the cache only on a match.
- The ledger is written before files are extracted, so an interrupted install can be undone.
- Keys are stored as hashes, and the login path rejects a row it cannot decode.
- The five Rust files sampled had 6–12% comment lines. The excess is in the documents, not the code.

## Baseline

Record these before the first fix and after each batch.

```sh
cargo fmt --all -- --check
cargo clippy --workspace --all-targets
cargo test --workspace --locked
```

```powershell
pwsh -File installer/tests/Run-AllTests.ps1   # Windows, needs a desktop session
```

Also run `cargo audit` in both workspaces, and note the `.exe` size and the largest documents.

| Check | Before the first fix | After CR-18 |
|---|---|---|
| fmt, tests | pass | pass |
| clippy | fails on nightly only | passes on the pinned 1.98.1 |
| `Run-AllTests.ps1` | wizard 145 of 146 (CR-13) | all pass, wizard 151 of 151 |
| `cargo audit`, workspace | 13 vulnerabilities, 8 warnings | 8 and 1, all from `libsql`'s remote client |
| `cargo audit`, installer | 3 vulnerabilities, 3 warnings | clean |
| Installer `.exe`, limit 700 kB | 626.5 kB | 627.5 kB |
| Markdown in the repository | 364 KB | 278 KB |
| Largest documents | not kept | `installer/DESIGN.md` 36 KB, `installer/CLAUDE.md` 35 KB, `deploy/README.md` 25 KB |

CI passed at `c78f0c1` with the pinned inputs, `deploy/test-container.sh` on real Podman included.

## Order of work

1. CR-01 with its test, then CR-02.
2. CR-03, together with the VPS repository.
3. CR-07, then CR-04 and CR-05.
4. The leads, then CR-06, CR-08 and CR-09.

A shared updater for this project and Dashboard is planned in the VPS repository. Fix CR-01 here
first. The shared version must pass the same tests.

## Log

| Date | Finding | Change |
|---|---|---|
| 2026-12-27 | all | First review |
| 2026-12-28 | CR-01 | Reproduced, then fixed with `deploy/test-pacenotes-update.sh` in CI. Also found there: a failed first install reported success when tried again |
| 2026-12-28 | CR-02 | LF for every text file; `git ls-files --eol` shows no CRLF, and the schema hash is unchanged |
| 2026-12-28 | CR-03 | `token backup` and a tested restore. The nightly run is set up from the VPS repository |
| 2026-12-28 | CR-07 | Contradictions fixed, three more found on the way. Finished history removed at the maintainer’s choice; both files name the tag that holds it |
| 2026-12-28 | CR-04 | Hardened. `deploy/test-container.sh` runs the image with the Quadlet’s options in CI; not run yet, as there is no Podman on the development machine |
| 2026-12-28 | CR-05 | `/ready` covers the start-up publish, the manifest and the database. The maintainer chose that a refused publish is not ready and an empty server is |
| 2026-12-28 | CR-10 | Lead confirmed and fixed: a deploy whose reader goes away rolls back. Covered by the update test |
| 2026-12-28 | CR-11 | Lead confirmed and fixed. The container test checks in CI that real Podman prints both IDs the same way |
| 2026-12-28 | CR-12 | Found by reading the wizard, reproduced and fixed. `Test-WizardDownload.ps1` has a ninth pass for going back |
| 2026-12-28 | CR-13 | The baseline’s one failing wizard check was the test, not the installer |
| 2026-12-28 | CR-14 | Refused while the archive is read, so before anything is written |
| 2026-12-28 | CR-15 | Reproduced with two folders and fixed; covered by the ninth pass of `Test-WizardDownload.ps1` |
| 2026-12-28 | CR-16 | Reproduced and fixed; covered by the ninth pass |
| 2026-12-28 | lead | The rest of the installer is read: CR-12 to CR-16 came from it. zip, i18n, elevation, the workers and the UI wrappers gave nothing else |
| 2026-12-28 | lead | `Test-WizardDownload.ps1`: seven copies of the walk to scene 3 and three stand-in servers became one helper each; same 151 checks. What is left needs the wizard: the ledger, cache and restore rules behind it have their own tests in `cargo test` |
| 2026-12-28 | CR-17 | Patch updates taken in both workspaces. `libsql` 0.10.0 tried and left: same old TLS stack |
| 2026-12-28 | CR-06 | Pinned, with one script that refreshes the pins. The nightly-only clippy failures of the baseline are gone with it |
| 2026-12-28 | CR-08 | Deleted after a successful publish. A longer history has to be copied elsewhere, as `deploy/README.md` now says |
| 2026-12-28 | CR-09 | All reproduced with tests. Raised to Medium: revoking a mistyped raw key reported success |
| 2026-12-28 | CR-18 | The lead about `conflict_reports` leads here: the crash is rare and leaves no assertion, as in the run first seen. CR-17 said `libsql` 0.10.0 needs CMake; it does not with the features used here |
| 2026-12-28 | CR-17 | The maintainer keeps the remote client, with its advisories, while the database is local |
| 2026-12-28 | lead | Both host leads checked on the host, read only, and rejected |
| 2026-12-28 | CI | First run with all fixes passed: CR-04 and CR-06 are confirmed, and real Podman prints both IDs of CR-11 the same way |
| 2026-12-28 | release | 2.1.0 released and deployed by the previous `pacenotes-update`, healthy and ready. CR-01, CR-10 and CR-11 wait for the new updater on the host |
