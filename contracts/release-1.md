---
status: draft
---
# release/1: a release tag, checked, for other programs

What `tuteur release verify TAG --json` prints: for one release tag, in its provider's own checkout, whether the tag
is signed by a known key, whether the release branch contains it, whether each remote has the same tag, and the NAR
hash of its `git archive`. A program that tracks releases across repositories, such as grove, reads this contract
instead of `git verify-tag`, `git ls-remote` and a hand-run `nix flake prefetch`.

| | |
|---|---|
| Version | 1: the `version` of `tuteur release verify --json` |
| Producer | tuteur, from 0.4.0 |
| Reader | grove; any program that records or gates releases |
| Owner | tuteur |
| Schema | [release-1.schema.json](release-1.schema.json) (JSON Schema 2020-12) |
| Fixtures | [fixtures/release-1/](fixtures/release-1/): `pass.json`, `fail.json`, `unknown.json` |

## Shape

```
tuteur release verify [-C REPO] [--signers FILE] [--branch NAME] [--json] TAG
```

It reads the checkout's git objects, its signers file and its remotes as data, and runs nothing from the
repository. It changes nothing. A fact that needs the network and cannot be read is `unknown`, with a `reason`,
never an error. The facts depend only on the tag, its commit, the signers file and the remotes, so a reader can
keep a `pass` keyed by (tag, commit) until the signers file or a remote changes.

```json
{ "version": 1, "repo": "/home/ada/src/page-rules", "tag": "v1.0.0",
  "object": "80dd959…", "commit": "c646f7c…", "result": "pass",
  "signature": { "status": "pass", "reason": null, "signed": true, "principal": "daniel@person",
                 "class": "person", "signers": "refs/heads/main:.forgejo/allowed_signers" },
  "branch": { "status": "pass", "reason": null, "name": "main", "ref": "refs/heads/main", "head": "c646f7c…" },
  "mirrors": { "status": "pass", "reason": null,
               "remotes": [ { "name": "origin", "url": "https://github.com/ada/page-rules.git",
                              "object": "80dd959…", "commit": "c646f7c…", "status": "pass", "reason": null } ] },
  "nar_hash": { "status": "pass", "reason": null,
                "export": "sha256-P2FEaHMJ…", "tree": "sha256-DCubXYfY…" } }
```

### The report

| Field | Type | Meaning |
|---|---|---|
| `version` | number | `1` |
| `repo` | string | the checkout's top, an absolute path |
| `tag` | string | the tag's name, as given |
| `object` | string or `null` | the annotated tag's object (40 hex digits; 64 in a SHA-256 repository); `null` for a lightweight tag |
| `commit` | string | the commit the tag peels to |
| `result` | `"pass"`, `"fail"` or `"unknown"` | `fail` when a fact fails; else `unknown` when a fact is unknown; else `pass` |
| `signature`, `branch`, `mirrors`, `nar_hash` | object | the facts ([below](#facts)) |

### Facts

Every fact has a `status`, `pass`, `fail` or `unknown`, and a `reason`: `null` for `pass`, else a sentence that says
why. The other fields of each:

| Fact | Field | Meaning |
|---|---|---|
| `signature` | `signed` | the tag carries a signature, verified or not |
| | `principal` | the principal in the signers file whose key verified the signature; `null` unless `pass` |
| | `class` | the principal's class, after its last `@`: `person`, `routine`, `agent` (`agent@HOST`) or `other`; `null` unless `pass` |
| | `signers` | the signers file: `--signers`' absolute path, or `REF:.forgejo/allowed_signers`, the release branch's copy; `null` when there is none |
| `branch` | `name` | the release branch, `--branch` (default `main`) |
| | `ref` | the ref read: `refs/heads/NAME`, else `refs/remotes/origin/NAME`; `null` when neither exists |
| | `head` | that ref's commit, or `null` |
| `mirrors` | `remotes` | one entry for each git remote, in `git remote`'s order: `name`, `url`, the remote's tag `object` and `commit` (`null` when it has no such tag, or cannot be read), and its own `status` and `reason`. `mirrors.status` is the worst of theirs, and its `reason` joins theirs |
| `nar_hash` | `export` | the NAR hash (SRI) of the tag's `git archive` under the repository's `export-ignore` and `export-subst` rules: what a `github:` input, or a `git` input with `exportIgnore`, locks |
| | `tree` | the same of the whole tree: what a `git` input without `exportIgnore` locks |

When each fact passes or fails:

- **signature:** `pass` when the tag is annotated and its signature verifies against the signers file (an ssh
  `allowed_signers` file, as `git verify-tag` reads it). `fail` for a lightweight tag, an annotated tag without a
  signature, or a signature that does not verify against the file (an unknown key; a bad, expired or revoked
  signature; a signature that is not ssh). `unknown` when the tag is signed and there is no signers file: no
  `--signers`, and no `.forgejo/allowed_signers` on the release branch. The default file is the release branch's,
  never the tag's own commit's, so that a tag cannot vouch for itself. The tagger field is never read.
- **branch:** `pass` when the branch contains the tag's commit; `fail` when it does not, or when there is no such
  branch.
- **mirrors:** per remote, `pass` when it has the tag at the same tag object (so the same signature); `fail` when it
  has no such tag, has it at another commit, or has another tag object at the same commit (re-tagged or re-signed);
  `unknown` when `git ls-remote` fails, or inside a pot run that does not reach the URL. With no remotes,
  `mirrors` is `unknown`. Only the tag is compared: a remote's branches are not read.
- **nar_hash:** `pass` with both hashes; `unknown` when they cannot be computed. It is a value, not a comparison:
  a reader compares it with a lock's `narHash`. `tuteur check` computes the same hash for its pins.

### Exit status

| Status | When |
|---|---|
| 0 | every fact passes |
| 1 | a fact fails; or the checkout, the tag or the `--signers` file cannot be read (a `tuteur:` message on stderr, and no report) |
| 2 | a usage error: no tag, two tags, an unknown option |
| 3 | no fact fails, and one is unknown |

Without `--json`, it prints one line per fact (and per remote), each with its status and reason, then
`tuteur: release TAG: RESULT`.

## Schema and fixtures

[release-1.schema.json](release-1.schema.json) describes what this release emits, and its objects are closed: a
new field is a new version. tuteur's tests validate every report that `tests/run.sh release` produces against it,
and the `contracts` section validates the fixtures.

The fixtures in [fixtures/release-1/](fixtures/release-1/) are for readers: test against them, not against a live
`tuteur release verify`. `pass.json` is a person-signed release on `main` and its one remote. `fail.json` is an
unsigned tag on another branch, not pushed. `unknown.json` is a signed tag with no signers file on `main`, and a
remote that cannot be read.

## Compatibility

- **Values are added, never fields,** within version 1: a new `class`, a new `status`. A reader ignores what it does
  not know, and treats a status it does not know as `unknown`. Do not use the schema to reject a newer tuteur's
  report.
- **Reasons are text.** Their wording may change in any release; a reader shows them, and decides on the fields.
- **A new field, or a changed meaning, is release/2.** tuteur then prints `version: 2`.

## Sources

- [lib/release.sh](../lib/release.sh): `tuteur release verify` and each fact
- [lib/common.sh](../lib/common.sh): `tag_signer` and `signer_class` (shared with `tuteur ci signers`),
  `archive_hash` (shared with `tuteur check`), and `pot_reaches`
- [lib/tuteur.sh](../lib/tuteur.sh): the command
