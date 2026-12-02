---
status: draft
---
# release-check/1: a commit, checked before it is tagged, for other programs

What `tuteur release check VERSION --json` prints: for one commit of a provider, in the provider's own checkout,
whether it is ready to be tagged as release `VERSION` by the **pre-tag rules** (below), and when it is, the steps that
tag and publish it. A program that gates or starts releases, such as grove's Land and tag, reads this contract and
shows or runs the steps under its own approval; tuteur only prints them. After the tag is pushed,
[release/1](release-1.md) (`tuteur release verify`) checks the release itself.

| | |
|---|---|
| Version | 1: the `version` of `tuteur release check --json` |
| Producer | tuteur, from the release after 0.4.1 |
| Reader | grove; any program that tags or gates releases |
| Owner | tuteur |
| Schema | [release-check-1.schema.json](release-check-1.schema.json) (JSON Schema 2020-12) |
| Fixtures | [fixtures/release-check-1/](fixtures/release-check-1/): `ready.json`, `not-ready.json`, `unknown.json` |

## Shape

```
tuteur release check [-C REPO] [--branch NAME] [--json] VERSION [COMMIT]
```

`VERSION` is `X.Y.Z` or `vX.Y.Z`; either names the same release. `COMMIT` is any revision that names a commit,
default the default branch's head as the publishing remote has it (`refs/remotes/origin/main`), so an unpushed
local commit is never the default. It reads git objects, the local tags and each remote's tags (`git ls-remote`), and
runs nothing from the repository. It changes nothing: no fetch, no tag, no push. Fetch first: a stale
remote-tracking branch or a missing tag reads as the checkout has it.

```json
{ "version": 1, "repo": "/home/ada/src/page-rules", "name": "page-rules",
  "release": "1.1.0", "tag": "v1.1.0", "commit": "8a9f383…", "previous": "v1.0.0",
  "result": "pass", "message": "page-rules v1.1.0",
  "rules": {
    "tag": { "status": "pass", "reason": null, "local": null,
             "remotes": [ { "name": "origin", "url": "https://github.com/ada/page-rules.git",
                            "status": "pass", "reason": null } ] },
    "branch": { "status": "pass", "reason": null, "name": "main", "ref": "refs/remotes/origin/main", "head": "8a9f383…" },
    "changelog": { "status": "pass", "reason": null, "file": "CHANGELOG.md",
                   "heading": "## v1.1.0 - 2026-12-01", "digest": "sha256:5c0e…" },
    "version_file": { "status": "skip", "reason": "no release.json at 8a9f383: the version is the tag's alone",
                      "file": null, "found": null },
    "descends": { "status": "pass", "reason": null, "previous": "v1.0.0", "commit": "c646f7c…" },
    "docs": { "status": "pass", "reason": null, "previous": "v1.0.0", "hits": [] } },
  "next": [
    { "class": "sign", "cwd": "/home/ada/src/page-rules",
      "argv": ["git", "tag", "-s", "-m", "page-rules v1.1.0", "v1.1.0", "8a9f383…"] },
    { "class": "read", "cwd": "/home/ada/src/page-rules", "argv": ["git", "tag", "-v", "v1.1.0"] },
    { "class": "push", "cwd": "/home/ada/src/page-rules",
      "argv": ["git", "push", "origin", "refs/tags/v1.1.0"] },
    { "class": "read", "cwd": "/home/ada/src/page-rules",
      "argv": ["tuteur", "release", "verify", "-C", "/home/ada/src/page-rules", "--json", "v1.1.0"] } ] }
```

### The report

| Field | Type | Meaning |
|---|---|---|
| `version` | number | `1` |
| `repo` | string | the checkout's top, an absolute path |
| `name` | string | the repository's name: the publishing remote's URL's last segment, without `.git`; else the checkout's folder. The `docs` rule and the message use it |
| `release` | string | the version, `X.Y.Z`, without a `v` |
| `tag` | string | the tag to make: `vX.Y.Z`, or `X.Y.Z` when the previous release's tag is bare (no `v`) |
| `commit` | string | the commit checked (40 hex digits; 64 in a SHA-256 repository) |
| `previous` | string or `null` | the previous release: the newest version tag here older than `release`, by semver; `null` when there is none |
| `result` | `"pass"`, `"fail"` or `"unknown"` | `fail` when a rule fails; else `unknown` when a rule is unknown; else `pass` (a `skip` counts as a pass). `pass` is **ready** |
| `message` | string | the tag's message, in the previous release tag's style: `NAME vX.Y.Z` when its subject starts `NAME vPREV`, `NAME X.Y.Z` when it starts `NAME PREV` (without the `v`), else the bare tag. A reader may replace it, as with a summary after a colon |
| `rules` | object | the pre-tag rules, by name ([below](#the-pre-tag-rules)) |
| `next` | array | when `result` is `pass`, the steps ([below](#steps)); else empty |

### The pre-tag rules

Every rule has a `status`, `pass`, `fail`, `unknown` or `skip` (the rule does not apply), and a `reason`: `null` for
`pass`, else a sentence that says why. They are the rules asst's lander applied before it printed a `git tag -s`
(its "release/1" conventions, a name this contract does not use: tuteur's [release/1](release-1.md) is `release
verify`'s report).

| Rule | Passes when | Fields |
|---|---|---|
| `tag` | No tag of the release, `vX.Y.Z` or `X.Y.Z`, is here or on any remote: tags never move. `fail` when one is, or when there is no remote (nowhere to push it); a remote that `git ls-remote` cannot list (or that a pot run does not reach) is `unknown` | `local`: the tag here, or `null`. `remotes`: one entry per git remote, in `git remote`'s order: `name`, `url` (without an http(s) URL's credentials), its own `status` and `reason`. The rule's status is the worst of theirs, and `fail` with a tag here |
| `branch` | The default branch contains the commit, read as `refs/remotes/REMOTE/NAME`, else `refs/heads/NAME`. The branch is `--branch NAME`, else the publishing remote's `HEAD` (`refs/remotes/origin/HEAD`), else `main`; the publishing remote is `origin`, else the first remote | `name`, `ref` (`null` when neither exists), `head` |
| `changelog` | `CHANGELOG.md` at the commit has the release's section: a line `## vX.Y.Z`, `## X.Y.Z` or `## [X.Y.Z]`, then the end of the line, a space or `]` (the headings `tuteur changelog` reads) | `file`: `CHANGELOG.md`. `heading`: the section's first line. `digest`: `sha256:` and the SHA-256 of the section from its heading to the next `## ` line, trailing blank lines and trailing white space dropped, ending in one newline: the digest asst's landing plans record. Both `null` unless `pass` |
| `version_file` | When the commit has a `release.json`, `{"release": 1, "version": {"file": PATH, "pattern": REGEX}}`, the first line of `PATH` that `REGEX` matches has the release, `X.Y.Z`, as its first group. `skip` without a `release.json`. `REGEX` is matched one line at a time, by jq (Oniguruma) | `file`: `PATH`, or `null`. `found`: the version found, or `null` |
| `descends` | The commit descends from the previous release's commit. `skip` when there is no previous release | `previous`, `commit` (the previous release's commit), both `null` when skipped |
| `docs` | No Markdown file at the commit (`*.md`, but the top `CHANGELOG.md`) names the previous release as `NAME/PREV` or `NAME@PREV`, where `NAME` is `name` and `PREV` the previous tag, not followed by more of a version (`v1.0.01` and `v1.0.0.1` are not `v1.0.0`): a pin that the release should move. Submodules are not read. `skip` when there is no previous release | `previous`, `hits`: `PATH:LINE` for each |

### Steps

Each step is `{class, cwd, argv}`: `argv` is the command, one word per item, to run in `cwd` (the checkout's top)
without a shell. `class` is grove's step class: what the step needs before a reader runs it.

| Class | Step | What it does |
|---|---|---|
| `sign` | `git tag -s -m MESSAGE TAG COMMIT` | makes the signed tag, with whatever key the person's git config signs with |
| `read` | `git tag -v TAG` | checks the new tag's signature before it leaves the checkout (against git's `gpg.ssh.allowedSignersFile` for an ssh key): a tag signed by the wrong key is caught before it is pushed, since a pushed tag never moves. It changes nothing |
| `push` | `git push REMOTE refs/tags/TAG` | publishes it to the publishing remote; the full ref, so a branch of the same name is never pushed |
| `read` | `tuteur release verify -C REPO --json [--branch NAME] TAG` | checks the release, [release/1](release-1.md); `--branch` only when the branch is not `main`. It changes nothing |

They come in that order (sign, read, push, read), and only in a `pass` report. A reader stops at the first step that
fails. tuteur never runs them. `tuteur` in the `read` step is
whatever runs tuteur for the reader, such as `nix run github:danielnaab/tuteur --`.

### Exit status

| Status | When |
|---|---|
| 0 | ready: every rule passes or is skipped |
| 1 | a rule fails; or the checkout or `COMMIT` cannot be read, or there is no `COMMIT` and no default branch (a `tuteur:` message on stderr, and no report) |
| 2 | a usage error: no version, a version that is not `X.Y.Z` or `vX.Y.Z`, two commits, an unknown option |
| 3 | no rule fails, and one is unknown |

Without `--json`, it prints one line per rule, with its status and reason, then
`tuteur: release check TAG: ready; next, in REPO:` and the steps, quoted for a shell; or `not ready`, or `unknown`.

## Schema and fixtures

[release-check-1.schema.json](release-check-1.schema.json) describes what this release emits, and its objects are
closed: a new field is a new version. tuteur's tests validate every report that `tests/run.sh releasecheck`
produces against it, and the `contracts` section validates the fixtures.

The fixtures in [fixtures/release-check-1/](fixtures/release-check-1/) are for readers: test against them, not
against a live `tuteur release check`. `ready.json` is a commit on `main` with its section, after `v1.0.0`.
`not-ready.json` is the same release while `USING.md` still names `page-rules@v1.0.0`. `unknown.json` is the ready
commit with a second remote that cannot be read.

## Compatibility

- **Values are added, never fields,** within version 1: a new `status`, a new step `class`. A reader ignores what
  it does not know, treats a status it does not know as `unknown`, and runs no step whose class it does not know.
  Do not use the schema to reject a newer tuteur's report.
- **A new rule is a new field,** so it is release-check/2.
- **Reasons are text.** Their wording may change in any release; a reader shows them, and decides on the fields.
- **A new field, or a changed meaning, is release-check/2.** tuteur then prints `version: 2`.

## Sources

- [lib/release.sh](../lib/release.sh): `tuteur release check` and each rule
- [lib/common.sh](../lib/common.sh): `is_semver` and `newer` (the previous release), `pot_reaches`
- [lib/tuteur.sh](../lib/tuteur.sh): the command
- asst's lander, `domain/landing.py` (`tag_verdict`, `changelog_section`, `version_in_source`,
  `self_pin_pattern`, `tag_message`): the rules this command took, in Daniel's private assistant repository
