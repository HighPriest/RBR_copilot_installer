# Changelog

## 2026/12/28 — dependencies: the breaking releases

`rand` 0.10, `sha2` 0.11, `tower-http` 0.7, `reqwest` 0.13, `windows-sys`
0.101, `miniz_oxide` 0.9 and `embed-resource` 3, which the update below left
out. Every direct dependency is now at its newest release. The installer
stays at 632 kB.

- `token mint` reports an error when Windows or Linux cannot supply random
  bytes. It used to panic.
- The installer's build fails when it finds no resource compiler. It used to
  carry on and produce an `.exe` without its dialogs.
- The installer now imports `combase.dll`, part of Windows since version 8,
  and `Test-BinarySize.ps1` accepts it.

## 2026/12/28 — dependencies: Rust 1.100.1 and compatible crate updates

The compiler goes from 1.98.1 to 1.100.1; 1.101.0 has no Docker image yet.
Every crate is at its newest compatible version, and CI uses actionlint
1.7.12 and D2 0.12.1. The installer grows from 627.5 to 632 kB.

Not taken, because each is a breaking release: `rand` 0.10, `sha2` 0.11,
`tower-http` 0.7, `reqwest` 0.13, `windows-sys` 0.101, `miniz_oxide` 0.9 and
`embed-resource` 3. `cargo audit` reports what it did before (CR-17).

For developers: rustup installs Rust 1.100.1 on the first `cargo` command.

## 2026/12/28 — server image: Debian trixie

The image is built on and runs on Debian 13 (trixie) instead of 12
(bookworm). Nothing changes for the operator: the next release brings it.

## 2026/12/28 — server: a database connection is closed once (CR-18)

`libsql` 0.6.0 closed each connection twice. The server and the `token`
commands use one connection, so they risked a crash only at exit; the tests,
which open many, sometimes did crash. `libsql` is now 0.10.0. The database
file is unchanged, and the previous release can still open it.

## 2026/12/28 — server: `token` commands fail instead of guessing (CR-09)

- `token revoke`, `grant` and `ungrant` with a raw `pcn_…` key that is not
  stored reported success. A mistyped leaked key looked revoked and stayed
  live. They now fail, without repeating the key.
- They took `%`, `_` or nothing at all as a wildcard; with one key stored,
  `token revoke %` revoked it. A hash is now at least 8 hexadecimal
  characters. `token list` prints 12.
- `token mint` stores the key and its grants together or not at all.
- `token list` stops on a damaged row instead of crashing or listing a
  revoked key as live.

## 2026/12/28 — server: old conflict reports are deleted (CR-08)

The report endpoint takes no key, and nothing removed what it stored: at the
rate limit, up to 112 MiB a day, for good. `manifest gen` reads the last 30
days, and now deletes the files older than that once it has published, which
is also at every container start. Only `conflicts-<date>.jsonl` files are
touched.

## 2026/12/28 — builds: every input has a fixed version (CR-06)

Builds used the newest stable Rust, moving base-image tags, Actions by major
version, and a script piped from the network, so a release could change with
no commit here. The compiler is now fixed in `rust-toolchain.toml`, images by
digest, Actions by commit, and the tools CI downloads by SHA-256.
`.github/update-pins.sh` refreshes them (`DEVELOPMENT.md` §6.1).

For developers: rustup installs Rust 1.98.1 on the first `cargo` command.

## 2026/12/28 — dependencies: security updates (CR-17)

`serde_json`, `url`, `webpki-roots`, `rustix`, `tokio` and a few yanked
versions updated for published advisories. The ones that remain are in the
code `libsql` uses for a remote database, which a local `auth.db` never
runs; `CODE_REVIEW.md` CR-17 has the choices.

## 2026/12/28 — installer: Enter right after typing a folder uses that folder (CR-16)

Scene 3 waits 400 ms after the last key before it looks at the folder.
Taking a route within that time used the previous folder, or said no game
was found. A route now looks at the typed folder first.

## 2026/12/28 — installer: another folder no longer inherits the first one's ticks (CR-15)

Going back to scene 3 and choosing a different game folder kept the package
tree of the first one: its ticks, its "installed" labels, even another
game's packages. Changing the folder or the game now starts the selection
again from what the new folder holds.

## 2026/12/28 — installer: packages cannot write into `.pacenotes\` (CR-14)

The ledger, the restore points and the download cache live in the game
folder's `.pacenotes\`, and a package could overwrite them like any other
file. A planted restore point would then decide which files a restore
deletes. Such a package is now refused whole, before anything is written.
Operators: do not zip a game folder together with its `.pacenotes\`.

## 2026/12/28 — installer: Back from the questions no longer locks the wizard (CR-12)

Going back from the configuration questions and pressing Download again
opened the download page with nothing running and Next, Back and Cancel all
disabled. The page remembered it had already run and did not start. Every
selection sent on from the tree now starts a transfer of its own, which
fetches only what the cache does not hold.

Cancel is also offered on the questions again: after a transfer it stayed
disabled there.

## 2026/12/28 — deploy: the running image is checked, not assumed (CR-11)

`pacenotes-update` accepted a release as soon as the `pacenotes` container
was healthy, whatever image it ran. With a unit whose `Image=` names
something else it reported success and changed nothing. It now compares the
container's image ID with the one it deployed, and a difference is a failed
deploy that says what to look at.

## 2026/12/28 — deploy: a lost connection rolls back too (CR-10)

When the SSH connection dropped during a deploy, the next line
`pacenotes-update` printed killed it. If that came before the rollback, the
unchecked image stayed `:current`, and every later restart used it.

From the moment `:current` moves until the new image is accepted, leaving
the script for any reason now rolls back. So a red `deploy` job always means
the previous version is running, unless the script says otherwise.

## 2026/12/28 — server: `/ready`, and deploys that check publishing (CR-05)

`/health` answers "ok" as long as the process runs, and the entrypoint
starts the server even when `manifest gen` fails. A release that broke
publishing therefore passed the updater's check and stayed live.

`GET /ready` is 200 only when the start-up publish worked, the manifest
loads and the auth database answers. The container's healthcheck uses it,
so `pacenotes-update` rolls such a release back. A new, empty server is
ready, and so is one that withheld some packages.

The cost, accepted by the maintainer: when it is the CONTENT that makes
`manifest gen` refuse, releases roll back too until it is fixed. The old
catalogue is served throughout.

`/health` is unchanged, since installers use it. Deploy the next release
before copying the new unit to the host: 2.0.1 has no `/ready`.

## 2026/12/28 — deploy: the container can write only its data (CR-04)

The server ran as root inside its container with a writable filesystem and
Podman's default capabilities. The Quadlet now sets `ReadOnly=`,
`NoNewPrivileges=` and `DropCapability=all`.

There is still no `USER` in the image. Root inside a rootless container is
the unprivileged host user, and any other user would no longer own the
files in `/data`.

A new CI job builds the image and runs it with the options read from the
Quadlet: publishing, a protected download, a conflict report, `token mint`,
`token backup`, and a clean stop. It is also the first CI check that builds
the image before a release does. The unit has to be copied to the host once.

## 2026/12/28 — docs: contradictions fixed, finished history removed (CR-07)

- `deploy/README.md` had a code block that was never closed, and said a
  download can answer 403. It cannot.
- `server/requirements.md` still described rules the code dropped in October:
  metadata inherited from the previous manifest, one bad sidecar stopping the
  whole run, and a 404 for a missing package whoever asks.
- `CLAUDE.md` presented `legacy/` as part of the repository, and
  `DEVELOPMENT.md` named a test file that does not exist.
- The Caddy snippet now says when its plain-HTTP block is safe.

`DESIGN-REVIEW.md` keeps only the findings still open (58 KB to 5 KB), and
this file only what changed since 2.0.1 (73 KB to 5 KB). Both name the tag
that holds the rest.

## 2026/12/28 — server: `token backup`, and a restore that is tested (CR-03)

Nothing backed up `auth.db`, and copying the file while the server runs can
lose the newest keys, which WAL mode keeps in `auth.db-wal` until a
checkpoint. `pacenotes-server token backup <file>` writes a consistent copy
with SQLite's own `VACUUM INTO`, so the host needs no `sqlite3`. It writes
to a temp file first, so a failed run leaves the last good backup alone.

`deploy/README.md` lists what has no other copy and how to restore it. A
test restores a backup into an empty data root and checks that the
catalogue is served and an existing key still downloads. The nightly
schedule and the destination belong to the VPS repository.

## 2026/12/28 — repository: LF line endings on every checkout (CR-02)

`.gitattributes` covered `*.sh` and the schemas. `deploy/pacenotes-update`
has no extension, so a Windows checkout gave it CRLF, and a copy taken from
there stopped on the host at `set: pipefail: invalid option name`. The
Quadlet and its env file were affected too, and Podman keeps a trailing
carriage return as part of an environment value.

Every text file is now LF in every checkout, and binaries are marked. The
schemas keep their `-text` rule, and their hashes are unchanged. An
existing Windows checkout keeps its old endings until its files are written
again: with nothing uncommitted, `git rm -r -q --cached . && git reset
--hard` does that.

## 2026/12/28 — deploy: a release that does not start is rolled back (CR-01)

`pacenotes-update` ran `systemctl restart` on its own line under `set -e`,
so a container that failed to START ended the script there, with `:current`
left on the broken image. Only a container that started and stayed
unhealthy was rolled back. Both now take the same path, and the message
says which of the two happened.

Two more cases came out of the test:

- A crashing release can use up the unit's three starts an hour, and
  systemd then refused the restart that would have rolled it back. The
  script clears the counter before each restart.
- A failed FIRST install left its image tagged `:current`, so running the
  same version again said "already running; nothing to do" and exited 0.
  The tag is now removed.

`deploy/test-pacenotes-update.sh` covers all of it with stub `podman` and
`systemctl` commands, and CI runs it. It fails nine checks against the old
script. The two failure cases still have to be confirmed on a real host.

## Up to 2.0.1

In git: `git show v/2.0.1:CHANGELOG.md`.
