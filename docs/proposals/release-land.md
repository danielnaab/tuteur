---
status: draft
---
# Proposal: landing plans and the lander in tuteur

A proposal, written 2026-12-02, for Daniel to decide. Nothing here is built. It proposes that signed landing plans
(`landing-plan/1`) and the program that lands them move out of `asst`, Daniel's private assistant CLI, into
tuteur, as `tuteur release plan` and `tuteur release land`. Each section gives options and a recommendation; the
[decisions](#decisions-for-daniel) close it. Once decided, the outcome becomes a section of
[Decisions](../decisions.md) and this page is deprecated.

## Why

grove, which is public, wants a **Land** action on a pull request item: on Daniel's `y` it builds a landing plan,
signs it with his key (`ssh-keygen -Y sign -n landing-plan`), and runs the lander. Today the lander is
`asst land --plan FILE [--sign-tags]`, in a private repository. Two problems:

- **A public tool must not depend on a private one.** Until this is decided grove calls whatever command its
  configuration names (`[release] land` in `grove.toml`), so it never names `asst`. That keeps grove clean, but
  leaves the only lander private.
- **The lander re-implements tuteur's release rules.** Before a tag it reads the changelog's `## vX.Y.Z` section
  (as tuteur's `changelog_between` does), checks that the tag descends from the previous release, and verifies
  tag signatures against an allowed signers file (as `tuteur release verify` does). Two copies drift.

## What exists today

`asst land --plan` (built 2026-11-28, used for every multi-repository release since; about 1,250 lines of Python
for the plan, rules and command, 1,350 for its services and adapters, 1,600 lines of tests):

- **The plan** is a Markdown record holding exactly one ```` ```toml ```` block, read strictly: unknown keys,
  wrong types, unknown kinds or hosts are reasons, all listed at once. `plan = 1`, `id` (must be the file's
  name), `created` and `expires` (offset datetimes), `prepared_by = { principal, run? }`, `record?`, then
  `[[entry]]` tables and `[[expect]]` lines (printed, never run). An entry is a `merge` (`repo = HOST/OWNER/NAME`,
  `pr`, `head = {ref, sha}`, `base = {ref, sha}`, `check`, `diff = {files, insertions, deletions}`,
  `touches_authority?`) or a `tag` (`repo`, `tag = vX.Y.Z`, `sha`, `message`, `changelog = sha256:…` of its
  section, `version?`). Every commit is a full 40-hex SHA.
- **The signature** is of the whole file, `ID.md.sig` beside it, verified with `-Y find-principals` then
  `-Y verify -n landing-plan` against the pot root's `releaseSigners`, found through `~/.config/pot/launcher` and
  the root manifest it names. Every path must be in the Nix store; no flag or variable names another file.
- **A merge** fast-forwards `base.ref` from `base.sha` to `head.sha`: on GitHub through the refs API
  (`PATCH git/refs/heads/BASE`, `force: false`); on Forgejo by approving the head and merging with
  `Do: fast-forward-only` and `head_commit_id`. Before that it runs the entry's `check` (`release`: the head's
  `apps.<system>.release-check`, else `nix flake check`; `none`; or a command the plan names) on a copy of the
  head's tracked files, and confirms the diffstat and the authority paths the plan states.
- **A tag** is checked (the changelog section and its digest, `release.json`'s version where a repository has
  one, descent from the previous release, no doc still naming the previous release, the commit on the default
  branch), then the run stops with exit 3 and prints `git tag -s` commands; with `--sign-tags`, run in Daniel's
  session, it signs with his git key, verifies the new tag against the same signers (namespace `git`), and pushes
  that one ref.
- **Re-read, stop, re-run.** Preflight every entry read-only; re-read each just before acting; stop at the first
  divergence; never roll back; skip what is already true, so a re-run resumes. A real run writes `ID.outcome.json`
  (`outcome: 1`). `asst land plan SPEC… --id ID --out DIR` writes a plan from `OWNER/NAME#PR` and
  `OWNER/NAME@vX.Y.Z[=SHA]` specs. Exit 0 done, 1 blocked, 3 stopped at a tag for Daniel's key.

grove reads plan files leniently (id, created, expires, entries) and outcome files (`outcome`, `digest`,
`signer`, `reasons`, `entries[].action`, `stopped`), with fixtures copied from asst because no schema exists.

## 1. Scope: what moves

tuteur's scope is "Nix, git submodules, and a tag comparison" ([Decisions](../decisions.md#scope-nix-git-submodules-and-a-tag-comparison)).
`release verify` already stretched it to checking a provider's own releases. Landing goes further: it merges and
pushes. That needs a new decisions section, whatever else is chosen.

Options for where the lander lives:

- **A. tuteur.** It owns the release rules, `release verify` and its signer checks, and already writes to a forge
  (`ci pr` opens the upgrade PR with a token). One public owner for "what a release is" and "how one lands".
- **B. A new public repository** (a `lander`). Keeps tuteur small, but adds a seventh tool that depends on
  tuteur's rules through contracts, for one user.
- **C. grove.** grove is where a release starts and is watched, not what releases (release-flow stage 3), and a
  lander must also run from a terminal or an agent's plan without grove.

**Recommended: A**, with the scope widened by exactly one sentence: *tuteur may write to a forge to open its
upgrade pull request, and to fast-forward branches and push tags that a person-signed landing plan names.*

What moves:

| Moves to tuteur | Stays in asst |
|---|---|
| `landing-plan/1`: its contract, strict reader, schema and fixtures | the `upgrade` rule (steward's upgrade PRs) |
| plan building (`asst land plan`) | the `agent-change` rule (the agent account's `agent/*` PRs, enrollment from Forgejo collaborators) |
| signature verification (namespace `landing-plan`) | the authority paths of deploying repositories |
| fast-forward merges on GitHub and Forgejo | attention, alerts, mail, the vault note |
| tag checks, rebuilt on tuteur's own release code | |
| `--sign-tags`, and the printed `git tag -s` hand-off | |
| the outcome file | |

**The auto-merge rules** stay in asst for now. They judge PRs nobody signed, by author, with private facts (which
account is the agent, which repositories are enrolled, which deploy). The `upgrade` rule's tuteur-shaped clause
(every moved gitlink names a release tag) could later be a `tuteur ci` verdict that asst calls, but that is a
separate proposal, after this one is in use. **Recommended: they stay; revisit `upgrade` only.**

## 2. tuteur gaining forge writes

Today tuteur reads (git, `git ls-remote`, `nix`) and makes one write, `ci pr`'s, with `PR_TOKEN` passed to `curl`
as a header on a pipe. `release land` would make these and no others:

| Forge | Write | Refused by the forge when |
|---|---|---|
| GitHub | `PATCH /repos/O/R/git/refs/heads/BASE` `{sha: HEAD, force: false}`; one PR comment (the plan's note) | the move is not a fast-forward |
| Forgejo | `POST …/pulls/N/reviews` (approve, with the note; a comment if an approval of the head stands); `POST …/pulls/N/merge` `{Do: "fast-forward-only", head_commit_id: HEAD}` | the head moved, or the merge is not a fast-forward |
| any | `git push REMOTE refs/tags/TAG` (one new ref, never `--force`) | the tag exists |

Never: a force push, a branch deletion, a rebase on the forge, a merge commit, a write to a repository the plan
does not name.

**Which forges.** github.com, and any host its configuration says is Forgejo (asst hard-codes two hosts). The
host kind comes from git configuration, `git config tuteur.forge.HOST forgejo` (github.com needs none). GitLab
and others wait for a real case.

**Credentials, by reference only.** Options:

- **A. git's credential helper:** `git credential fill` for `https://HOST`, the same helper that pushes (`gh auth
  git-credential`, a keyring helper). Nothing new to configure, and nothing stored by tuteur.
- **B. A command per host:** `git config tuteur.forge.HOST.credential '!CMD'`, run only when a write needs it.
- **C. Environment variables** (`GH_TOKEN`, `FORGEJO_TOKEN`), as asst reads them.

**Recommended: A, with B as an override** for a host whose push credential is not an API token. C invites a token
into every child's environment. In every case the token is read just before each write, goes to `curl` as a header
on a pipe (as `ci pr`'s), and is never in the environment of the entry's `check`, which runs the head's code.

**Authority and threat model.** What makes a write legitimate is the plan's signature, not the token. The token is
Daniel's (Forgejo approves as him), so the lander must be unable to land anything a release signer did not sign:

- The signers file comes from a place an agent run cannot write ([section 4](#4-signers)); no flag names it for a
  real run.
- Everything signed is a SHA, and each write carries it (`force: false`, `head_commit_id`), so the forge refuses
  any move the plan did not sign, even if the lander has a bug.
- The `check` runs repository code. It runs without the token, on a copy of the tracked files, under the cache
  `~/.cache/tuteur/landing`; inside a pot run when there is one (pot then decides what it reaches).
- Limits, stated in the contract: a person's own session (where an unsandboxed agent may run as them) can replace
  any file in their home; the protection holds against agents in pot runs, which cannot. A plan's
  `touches_authority` lists the authority paths it changes; the lander refuses others ([section 3](#3-the-contract)).

**Least privilege.** The GitHub token needs `contents: write` and `pull_requests: write` on the plan's
repositories (a fine-grained token); the Forgejo token `write:repository`. tuteur checks nothing about scopes: a
refusal is reported per entry and stops the run, as today.

**Tests: fake forges.** `tests/stub-api.py` (Forgejo's pulls API, for `ci pr`) grows into a stub of both forges'
endpoints above, which keeps a branch table and enforces the forges' own refusals (non-fast-forward, moved head,
existing tag), and records each request and its `Authorization` header so a test can assert that the check never
saw a token. Merges and tags run against real git repositories and real `ssh-keygen` with throwaway keys, as the
`release` section of `tests/run.sh` does. No test reaches a real forge.

## 3. The contract

Options:

- **A. Keep `landing-plan/1` byte for byte; tuteur becomes its owner.** Every signed plan in Daniel's records
  still verifies (the signature is of the file's bytes) and still reads; grove's reader is unchanged.
- **B. A tuteur-owned `landing-plan/2`** (a `version` key as tuteur's contracts use, hosts by kind, a cleaner
  outcome). Every existing plan becomes historical; grove reads two versions; nothing gained yet.

**Recommended: A.** Changes inside version 1 only where asst's are private details:

- **Hosts:** asst accepts two hard-coded hosts. tuteur accepts github.com and any configured Forgejo host. A plan
  for an unconfigured host is refused with that reason, so existing plans read the same on Daniel's machines.
- **Authority paths:** asst's list includes its deploying repositories' `flake.nix` and `flake.lock`. tuteur's is
  the generic list (`AGENTS.md`, `CLAUDE.md`, `grants.json`, `knowledge-base.yaml`, `.claude/`, `.pi/`,
  `.forgejo/`, `.github/`, `.githooks/`, `docs/boundaries.md`, at any depth), shared with `ci signers`' protected
  paths. Deploying repositories are never in a plan; asst's `agent-change` keeps their backstop.

**The outcome** becomes a contract too, `landing-outcome/1`, with asst's file as its version 1: `outcome: 1`,
`written`, `path`, `dry_run`, `digest`, `id`, `expires`, `signer`, `signers`, `reasons`, `entries` (`index`,
`kind`, `entry`, `action`, `reasons`, `notes`, `commands`), `expects`, `stopped`. `--json` prints the same
document; a real run also writes it beside the plan. grove's reader keeps working.

**Where they live:** `contracts/landing-plan-1.md` with `landing-plan-1.schema.json` (the TOML block, as JSON),
`contracts/landing-outcome-1.md` with its schema, and `contracts/fixtures/landing-plan-1/` (plans, `.sig` made with
a throwaway key and its signers file, and outcomes: done, blocked, stopped at a tag). grove's
`tests/contracts/landing-plan-1/` then copies tuteur's fixtures, as it does for release/1 and status/1.

**A name to fix:** potting-shed calls its release conventions "release/1" (the changelog section, `release.json`,
`apps.release-check`), but tuteur's [release/1](../../contracts/release-1.md) is `release verify`'s report.
**Recommended:** the conventions become tuteur's documented pre-tag rules (in [Publish a pattern](../guides/publish.md)
and the landing contract), `release.json` included, under no version name of their own.

## 4. Signers

asst finds `releaseSigners` through pot's launcher and its root manifest, which pot calls internal and unversioned.
tuteur reads two things of pot's today, both contracts ([Decisions](../decisions.md#two-repositories-tuteur-produces-kits-pot-runs-them)).
Options:

- **A. Copy asst:** launcher, then manifest, then `releaseSigners`. Works now; couples tuteur to pot's internals.
- **B. pot publishes it:** a field in a pot contract (doctor/2, or a `pot root --json`). A third pot contract for
  tuteur, and a pot release first.
- **C. A tuteur path of its own:** `~/.config/tuteur/release-signers`, home from the password database (not
  `$HOME`), which must resolve into `/nix/store`. Daniel's home-manager configuration links it to the same file as
  `programs.pot.releaseSigners`. As hard for an agent in a pot run to point elsewhere as asst's chain, and no pot
  coupling.
- **D. `--signers FILE`** as `release verify` takes it. Simple, but whoever runs the lander chooses who may sign.

**Recommended: C for a real run, and D only with `--dry-run`** (a dry run writes nothing, and grove's preflight
or a test may name fixtures' signers). The `ssh-keygen` is tuteur's own (`openssh` is already in its runtime
inputs). Plans and tags are checked against the same file, in namespaces `landing-plan` and `git`. If pot later
publishes its signers (B), tuteur can read that instead, without changing the contract.

## 5. Language and port cost

asst's lander is Python (stdlib, `httpx`, `typer`). tuteur is bash with `jq` and `awk` (5,600 lines in `lib/`,
tested by `tests/run.sh`, checked by shellcheck), plus Nix.

What there is to port:

| asst | Lines | In tuteur |
|---|---|---|
| `domain/landing.py` (plan, rules, tag checks, rendering) | 800 | `lib/landing.jq` (strict reading, verdicts), `lib/release.sh` (pre-tag rules) |
| `services/landing.py`, `landing_build.py` (run loop, plan building) | 650 | `lib/land.sh` |
| `adapters/landing_git.py`, `sshsig.py`, `pot_root.py` | 530 | `lib/land.sh`, `common.sh` (`tag_signer` exists) |
| `adapters/github.py`, Forgejo's landing calls | 200 | `lib/forge.sh` |
| `cli/commands/land.py`, `domain/land.py` (paths) | 150 | `lib/tuteur.sh`, `lib/land.sh` |
| landing tests and fakes | 1,600 | `tests/run.sh` sections `land` and `plan`, `stub-api.py` |

Options:

- **A. bash and jq**, in tuteur's style. The TOML block is read with Nix itself (`builtins.fromTOML`, with the
  `parse-toml-timestamps` feature so datetimes keep their type, as `{_type = "timestamp"}`: tried on Nix 2.34.6; without it Nix refuses datetimes), so no new
  dependency. Estimate: about 1,500 to 1,800 new lines in `lib/`, 800 to 1,000 in tests, 400 of contracts and
  reference docs; four to six agent sessions.
- **B. Python inside tuteur** (`lib/land/`, stdlib only, with `python3` added to the runtime inputs). The
  domain module moves almost verbatim; the adapters lose `httpx`. About 2,000 lines moved, 1,400 of tests;
  two to three sessions. A second language, toolchain (ruff, mypy) and test runner in a repository that has one.

**Recommended: A.** The rules worth sharing (changelog sections, tag signers, archive hashes) are already bash, the
test harness already builds real repositories and keys, and the pure rules suit `jq` as `migrate.jq` does. The
extra sessions buy one language.

**Phases**, each a tuteur release:

1. **Contracts** (0.5.0): `landing-plan/1` and `landing-outcome/1` pages, schemas and fixtures, from asst's tests.
   No code. grove takes its fixtures from tuteur.
2. **Read-only** (0.5.x): `release land --dry-run`: strict reading, signature, preflight of merges and tags.
   Parity: the dry run of every plan in Daniel's landing records, through both landers, gives the same entries
   and actions.
3. **Merges** (0.6.0): GitHub and Forgejo, the check, the outcome file.
4. **Tags**: the hand-off and `--sign-tags`.
5. **Plans**: `release plan`.
6. **asst steps back:** `asst land --plan` runs `tuteur release land` with the same arguments and prints a
   deprecation line for one release of asst; then it is removed, with `asst land plan`. grove's `[release] land`
   points at tuteur from phase 4.

## 6. The CLI surface

```
tuteur release plan [--id ID] [--out DIR] [--by PRINCIPAL] [--hours N] [--check release|none|CMD]
                    [--message REPO@vX.Y.Z=TEXT]... [--expect CONSUMER]... SPEC...
tuteur release land [--dry-run] [--sign-tags] [--json] [--signers FILE] PLAN
```

- `SPEC`: `[HOST/]OWNER/NAME#PR` (merge) or `[HOST/]OWNER/NAME@vX.Y.Z[=SHA]` (tag), as asst's. `plan` prints the
  path of `ID.md`, judges nothing, and is never signed by tuteur.
- `land --dry-run` is the preflight: it verifies the signature (or reports `signed: no`), reads every entry as if
  the earlier ones had landed, and writes nothing. With `--sign-tags`, tags read `would-tag` rather than
  `needs-daniel`. `--signers` is refused without `--dry-run`.
- Actions per entry, as asst's: `done`, `would-merge`, `merged`, `needs-daniel`, `would-tag`, `tagged`, `blocked`,
  `failed`, `not-reached`.

| Exit | `release land` |
|---|---|
| 0 | every entry done, or a dry run with nothing in the way |
| 1 | the plan is refused (schema, id, expiry, signature), or an entry is blocked or failed |
| 2 | a usage error |
| 3 | a real run stopped at a tag for a person's key (no `--sign-tags`) |

Exit 3 keeps asst's meaning, as `release verify`'s 3 ("not failed, not done") does in spirit. grove's
configuration then reads, for example:

```toml
[release]
land = ["tuteur", "release", "land", "--sign-tags"]   # grove adds --dry-run --json for the sign step
```

## Decisions for Daniel

1. **Home:** the lander and `landing-plan/1` move to tuteur, and tuteur's scope gains one sentence (forge writes
   for its upgrade PR, and for branches and tags a person-signed plan names). *Recommended: yes* (not a new
   repository, not grove).
2. **What moves:** the contract, its reader, plan building, signature checks, fast-forward merges, tag checks and
   `--sign-tags`, and the outcome file. *Recommended: yes.*
3. **Auto-merge rules:** `upgrade` and `agent-change` stay in asst. *Recommended: yes; revisit `upgrade`'s
   release-tag clause as a tuteur verdict later.*
4. **Forges:** github.com and configured Forgejo hosts only (`git config tuteur.forge.HOST forgejo`).
   *Recommended: yes.*
5. **Credentials:** git's credential helper per host, with a `tuteur.forge.HOST.credential` command override; no
   token in an environment variable or file of tuteur's, and none in the check's environment. *Recommended: yes.*
6. **Contract version:** keep `landing-plan/1` byte for byte, owned by tuteur; hosts by configuration and the
   generic authority list are the only changes. *Recommended: keep /1* (not a `landing-plan/2`).
7. **Outcome contract:** asst's outcome file becomes `landing-outcome/1` in tuteur, also what `--json` prints.
   *Recommended: yes.*
8. **Release conventions:** potting-shed's "release/1" conventions (changelog section, `release.json`, self-pins,
   `apps.release-check`) become tuteur's documented pre-tag rules, without the clashing name. *Recommended: yes.*
9. **Signers:** a real run reads `~/.config/tuteur/release-signers` (a Nix store file that home-manager links to
   pot's `releaseSigners`); `--signers` only with `--dry-run`. *Recommended: yes* (not pot's internals, not a new
   pot contract first).
10. **Language:** bash and jq, TOML through Nix's `fromTOML`; four to six sessions. *Recommended: bash and jq*
    (not Python in tuteur).
11. **Phases and deprecation:** contracts first (0.5.0), dry run, merges, tags, plans; then `asst land --plan`
    delegates to tuteur for one asst release and is removed. *Recommended: yes.*
12. **CLI and exits:** `tuteur release plan` and `tuteur release land [--dry-run] [--sign-tags] [--json]`, exits
    0, 1, 2 and 3 as above; grove's `[release] land` names it. *Recommended: yes.*

## Sources

- [lib/release.sh](../../lib/release.sh), [lib/common.sh](../../lib/common.sh) (`tag_signer`, `signer_class`,
  `changelog_between`), [lib/ci.sh](../../lib/ci.sh) (`ci pr`'s token handling), [tests/stub-api.py](../../tests/stub-api.py)
- [release/1](../../contracts/release-1.md), [CI security](../ci-security.md), [Decisions](../decisions.md)
- asst (private), read 2026-12-02: `packages/asst/docs/design.md` ("`asst land --plan`"),
  `src/asst/domain/landing.py`, `domain/land.py`, `services/landing.py`, `services/landing_build.py`,
  `adapters/{github,forgejo,landing_git,pot_root,sshsig}.py`, `cli/commands/land.py`, and the landing tests
- grove `src/sources/landing.rs` and `docs/concepts/inbox.md` (plan items), at `2f673e6`
- pot `docs/reference/pot.md` (`releaseSigners`) and `contracts/README.md` (the root manifest is internal)
