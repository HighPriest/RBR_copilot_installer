# Design review: what is still open

Reviewed 2026-10-24 at commit `06dfc91`. This file keeps only the findings
nobody has acted on, with their reasoning. An ID that other documents name
and this file does not (D1–D12, P1–P12, S1, C1, O1 …) was resolved; the full
review, with how each was fixed, is in git:

```sh
git show v/2.0.1:DESIGN-REVIEW.md
```

IDs: P = install model, S = server and publishing, C = several servers or
the cloud, O = deployment. Release work (signing, pinning, the hostname) is
tracked in `TASKS.md`, M7, not here.

## Before more than one server

### §5: What ties the design to one host

| Coupling | Breaks when |
|---|---|
| One mutable volume holds `auth.db`, the packages and `manifest.json` | two instances share it: SQLite over a network filesystem is unsafe |
| Every instance runs `manifest gen` at start | instances write one file at the same time |
| A reload is triggered by the mtime of `manifest.json`, read by a blocking `stat` on every request | object-storage mounts and some network filesystems report mtime poorly, and `stat` is slow on them |
| Packages are served by opening a local path | packages live in object storage |
| The MOTD is read from disk on every request | there is no shared disk |

A target that keeps the current simplicity:

- [ ] **Stateless instances.** Auth moves to remote libSQL or Turso, which is
      a `--db-url` change. Embedded replicas would give local reads, but need
      libsql's `replication` feature, dropped while the image was built on
      the 3 GB host; CI builds it now.
- [ ] **Publishing as a job.** `manifest gen` runs once, where the content is
      authored, and uploads the blobs (S4) and the manifest with a
      `generation` id. Instances load it on a timer or SIGHUP and swap an
      `Arc`: no clone and no `stat` per request.
- [ ] **A server-side `PackageSource`** (local files, object store,
      redirect), so `routes.rs` stays the same and `shared` does not change.
- [ ] **Downloads.** Public blobs straight from a CDN with immutable cache
      headers; protected ones authorized by the server, then redirected to a
      short-lived signed URL. The installer already drops the key on such a
      redirect.
- [ ] The MOTD served from the same storage as the manifest.

### S2: The server is trusted for everything, including code

The sha256 that protects a download comes from the same server as the zip,
and an overlay zip can write a DLL into the game folder. A compromised
server or mirror therefore runs code inside the game process. "No scripts in
packages" protects the installer, not the user.

- [ ] An ed25519-signed manifest, with the public key embedded in the
      installer. Measure the verifier against the size gate first.

### S4: Publishing is not atomic

`cp` writes a zip in place, so a download that starts meanwhile, or before
the next `manifest gen`, cannot match its hash. The server answers 503 when
the sizes differ, which hides the damage rather than preventing it.

- [ ] Content-addressed blobs (`data/<game>/blobs/<sha256>.zip`), written by
      `manifest gen`, with the folder tree kept as the authoring view.

### S5: `manifest gen`

- [ ] Reuse the previous sha when path, size and mtime are unchanged; every
      start hashes every zip.
- [ ] `--check`, a dry run that prints the diff, and `--strict`, which fails
      on warnings.

### S6: `/health` says "ok" even with nothing to serve

- [ ] `/ready`: whether the manifest loaded and the database answers.

### S7: The database

- [ ] Track the migration version. Every start re-applies idempotent
      statements, which the first `ALTER TABLE` breaks. The CLI should
      migrate and the server only check.
- [ ] Keep a `Database` handle and open a connection per request, since one
      shared connection serializes them all. Check that remote streams can be
      reused under concurrency.
- [ ] `PRAGMA foreign_keys = ON`: without it `ON DELETE CASCADE` does nothing.

### C4: Abuse and cost

- [ ] Per-address rate limits on `/download`, since cloud egress is billed.
- [ ] An option for structured JSON logs, for a log aggregator.

## Backlog

- [ ] **C2** Range requests and `Accept-Ranges`, with resume in the
      installer: a large voice pack that drops at 90 % starts from zero.
- [ ] **C3** A second hostname, tried when the first is unreachable, since a
      shipped `.exe` carries one for good.
- [ ] **P13** An optional sidecar key `replaces = [...]`. A package's path is
      its identity, so fixing a typo in a folder orphans its cache and ledger
      entries and changes the RBR step's `sounds=` path.
- [ ] **P15** Seek per entry instead of reading a whole zip into memory.
- [ ] **S3** A per-level label map, merged into the manifest: folder names
      such as `male` show untranslated in both languages.
- [ ] **S8** `last_used_at` and a per-key download count in `token list`, so
      a shared key can be noticed, and a `token rotate` command.
- [ ] **O2** The `:Z` option relabels the whole data tree at every start,
      which gets slower as packages accumulate.
- [ ] **§7** One WinHTTP session for a whole run, saving a TLS handshake per
      package.
