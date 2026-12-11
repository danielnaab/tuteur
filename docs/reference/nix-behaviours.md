---
status: working
---
# Nix behaviours

The Nix and git behaviours that tuteur depends on or works around, and the versions where they were seen.
Check this page again when you change Nix versions: tuteur's tests have a regression test for each row marked
**tested**.

Seen with Nix 2.34.6 and git 2.56.0, unless a row says otherwise.

## What a build sees of a pattern

For a git flake (`.`, `git+file:`, `git+https:`) with `inputs.self.submodules = true;`:

| Your tree | What Nix builds from |
|---|---|
| Clean: no tracked file modified or staged. Untracked files and changes inside a submodule do not count. | Each submodule **at the gitlink in `HEAD`, fetched from the URL in `.gitmodules`**. Uncommitted edits in a pattern, local commits in it, and even a staged gitlink move are ignored. |
| Dirty: any tracked file modified or staged | The working tree, **including each pattern's uncommitted edits** and whatever commit it has checked out. |

So the same `nix build` gives two results for one pattern edit, depending on an unrelated file. **tested**

More of the same rule:

- **Only files tracked in the pattern.** With a dirty parent, Nix reads a pattern's working tree but only the files
  that git tracks *in the pattern*. A new file there is missing from the build
  (`opening file '/nix/store/…-pattern-NAME/FILE': No such file or directory`) until git tracks it there; a
  file marked with intent to add (`git -C .patterns/NAME add -N FILE`) counts, but git then treats it as tracked
  with empty content: `git checkout -- .` empties it and `git reset --hard` deletes it. Stage it for real (`git add`), and commit it soon: `git reset --hard` deletes any
  staged new file, as git always does.
  **tested**
- **A file marked with intent to add makes the tree dirty.** `git add -N FILE` in the repository is enough
  for Nix to read the working tree; a plain `git commit` leaves the file out, `git commit -a` (or
  `git add -A` then a commit) takes it, and `git stash` refuses (`not uptodate. Cannot merge.`).
  [`tuteur try`](commands.md#try) uses this rule, at the repository's top only. **tested**
- **A pattern's own submodules.** With a dirty parent, Nix reads them from their working trees too, tracked
  files only.
- **Every submodule, not only patterns.** With `inputs.self.submodules = true`, Nix fetches every submodule
  that `.gitmodules` registers, wherever it is (a left-over `.graft/` entry from graft v1 too). One the build machine cannot
  read breaks every build: remove its entry, or make it readable.
- **`nix run .#tuteur` fetches first.** On a clean tree, `nix run .#tuteur …` (sync, check, upgrade) fetches every
  pattern at its gitlink before tuteur runs. A gitlink the provider's remote lacks (an unpushed fix) fails there
  with `Cannot find Git revision …`; run tuteur from its own flake instead:
  `nix run github:danielnaab/tuteur/v0.6.2 -- check -C .`.
- **A stale pattern.** After `git pull` without `submodule.recurse`, a pattern can be checked out at an older commit
  than the gitlink (`git submodule status` shows `+`). The clean tree builds the gitlink; the same commit with a
  note edited builds the old checkout. `tuteur check` fails on `+`. **tested**
- **An empty pattern and a dirty tree.** A fresh clone builds while it is clean (Nix fetches the patterns). Modify
  any tracked file, and Nix reads the empty folder and fails inside its fetcher, before tuteur can say anything:
  `error: Failed to fetch git repository 'file:///…/patterns/NAME'` (or a similar `Failed to fetch` naming the
  pattern's path). Fill the patterns: `git submodule update --init --recursive`. `tuteur upgrade` fills them itself
  before it re-locks an input, which edits `flake.nix` ([upgrade](commands.md#upgrade)). **tested**

The reliable ways:

- **To test a provider edit:** the provider's own tests, inside the pattern. To build the consumer with it,
  [`tuteur try`](commands.md#try), then `tuteur try --stop`. For a flake in a subdirectory,
  `nix build 'path:DIR#tools'` always reads the working tree. Never build `path:.` at a repository's top: it
  copies untracked and ignored files into the world-readable store.
- **To check what will merge:** commit, then `nix flake check` on a clean tree.

Other fetch rules, all **tested**:

- A gitlink committed at a commit that the provider's remote does not have fails evaluation:
  `Cannot find Git revision '<sha>' in ref 'refs/heads/main' of repository '<url>'`. Push the commit first,
  to any branch or tag.
- A commit reachable only from a tag, or only from a branch other than the default, is found.
- A fresh clone, or a new worktree, with empty patterns builds while its tree is clean: Nix fetches them
  itself. With a tracked file modified, it fails (below).

## Nix 2.27 or later

`inputs.self.submodules` is new in Nix 2.27. Older Nix ignores it, and the next row applies. Check with
`nix --version`. The `nixos/nix:latest` image that tuteur's workflows run on has 2.27 or later; to pin it,
map the runner label `nixos-latest` to an image with a fixed tag, such as `docker://nixos/nix:2.34.6`.

## Without `inputs.self.submodules`, a pattern is absent or empty

A git flake without `inputs.self.submodules = true;` has no pattern in its source. Before Nix 2.35, `.patterns/NAME`
is absent; from Nix 2.35 on, it is an empty folder. Either way Nix sets `self.submodules = false` (a `path:` or
tarball flake has no such attribute). Discovery by folder would then find no patterns and build an empty `tools`.
mkFlake reads `.gitmodules`, which is a tracked file and always present, and fails, on either version:
`tuteur: .gitmodules registers .patterns/NAME but the flake's source lacks it: add inputs.self.submodules = true; …`.
An empty pattern in a flake that does declare it (an unfilled checkout) is the warning to run
`git submodule update` instead. **tested** (on Nix 2.34 and 2.35)

## `github:` drops submodules; `git+https:` keeps them

`nix run github:OWNER/REPO` (a tarball) gets no submodules, even when the flake declares
`inputs.self.submodules`. A `git+https://…` reference keeps them: Nix adds `submodules=1` to the locked URL by
itself for a flake that declares it. To use a consumer's outputs from elsewhere (`nix run`, or another flake's
input, below), use `git+https:`. **tested**

A `github:` tarball has the submodule folders, empty. mkFlake then warns that the patterns are empty, and
builds `tools` without them.

## A flake with `inputs.self.submodules` can't be a `github:`, `path:` or tarball input

When another flake takes this one as an input, Nix applies `inputs.self.submodules` to that fetch, and every
scheme without submodules refuses it: `error: input attribute 'submodules' not supported by scheme 'github'`
(or `'path'`, `'tarball'`), when the consumer locks or evaluates. So:

- A flake that others take as an input (a provider's own flake, a library) must not declare it. tuteur's own
  flake does not (v2.13.0 did: v2.13.1 fixes it), and adds no pattern into its own outputs.
- To take a flake that declares it as an input, use `git+https://…` (or `git+ssh://`, `git+file://`).

**tested** (`tarball+file:` and `path:`; `github:` reported on Nix 2.34.6)

## Nested submodules

Nix fetches a pattern's own submodules, recursively, and ignores `update = none` and `active = false` in
`.gitmodules`. A nested submodule whose URL the consumer cannot read fails the consumer's evaluation:
`error: Failed to fetch git repository 'ssh://…'`. **tested**

git fills nested submodules only when asked: `git submodule update --init` without `--recursive` leaves
them empty. With a dirty tree Nix reads the working tree, and fails on an empty nested submodule:
`error: Failed to fetch git repository 'file:///…/patterns/nest/patterns/docs'`. So tuteur's `add`, `sync` and
`upgrade` fill a pattern's own submodules recursively, and `check` fails while they are empty. **tested**

A `path:` flake does not fetch nested submodules: they are in its build only if they are filled on disk. A
provider's `pattern.nix` must never read its own patterns. See [One level](../decisions.md#one-level).

## `path:` flakes in a subdirectory

A `path:` flake copies its directory's working tree, including filled submodules under it, their uncommitted
edits, and each submodule's `.git` file. A pattern must be under the flake's directory. After a fresh clone the
patterns are empty, and mkFlake warns `tuteur: … are empty in the flake's source, so the tools leave out what they give: run git submodule update --init --recursive (or tuteur sync)`.
**tested**

Nix 2.24 does not write the lock of a relative `path:` flake (`cannot fetch input … because it uses a relative
path`); Nix 2.34 does. Lock with the absolute path, `nix flake lock "path:$PWD/DIR"`, to work on both.

## `exportIgnore` and `submodules` together

`error: exportIgnore and submodules are not supported together yet` (`builtins.fetchTree`, 2.34). An input
that a flake fetches with `?exportIgnore=1` therefore cannot see a pattern. A flake that needs another
repository's pattern takes that provider as an input of its own instead. **tested**

## A polluted fetch cache locks the wrong tree

Nix's fetch cache (`$XDG_CACHE_HOME/nix`, by default `~/.cache/nix`) keeps the tree of each commit it has
fetched. A `git+file:` or `.` fetch of a commit keeps every file, the ones that the repository's `.gitattributes`
marks `export-ignore` too; a `github:` input of the same commit is GitHub's tarball, without them. On a machine
that fetched the commit the first way, a later `nix flake lock` or `nix flake update` of a `github:` input of it can
take the cached tree, and write that tree's `narHash` into `flake.lock`. Every build there passes; a machine
without that cache, such as CI, fetches the tarball and fails with `NAR hash mismatch in input 'github:…'`. tuteur
hit this three times (2026-11-14, -19 and -20), each time after a `git+file:` fetch had left the commit's whole tree
in the cache.

tuteur guards against it twice: `tuteur upgrade` fetches and locks tuteur's pin through an empty fetch cache of its
own, and `tuteur check` compares each pin at a version tag with its tag's `git archive`
([check](commands.md#check)). To lock by hand, use an empty cache:
`XDG_CACHE_HOME=$(mktemp -d) nix flake update INPUT`.

## A whole-source path drags in the whole consumer

Interpolating a sub-path of `inputs.self` (`"${inputs.self}/patterns/kb"`) makes a store path that depends on
the whole consumer source, so every tool that uses it rebuilds on every consumer commit. mkFlake copies each
pattern alone with `builtins.path` (filtering its `.git` file). A tool's store path then stays the same across
consumer commits. In a `pattern.nix`, use `pattern` and `patterns.NAME` for a pattern's files, never `consumer`. **tested**

## A flake at the repository's top copies every tracked file

A git flake's source is every file that git tracks, with uncommitted edits, copied into the world-readable
Nix store on every evaluation. Nix 2.24 and 2.34 have no lazy trees. See
[Keep private files out of the Nix store](../guides/flake-in-a-subdirectory.md).

## Sources

- [tests/run.sh](../../tests/run.sh): the Nix semantics regression tests (clean parent ignores a pattern edit;
  dirty parent uses it; an unpushed gitlink fails; a tag-only commit is fetched; `path:` uses the working
  tree), discovery without `self.submodules`, nested patterns, and pattern isolation.
- [lib/mk-flake.nix](../../lib/mk-flake.nix): the `.gitmodules` cross-check, the empty-pattern error, and the
  per-pattern `builtins.path`.
- [lib/common.sh](../../lib/common.sh): `nix_clean` (an empty fetch cache) and `pin_hash_problems` (each pin
  against its tag's `git archive`).
- The v2.13.0 design's prototypes P1 to P12 (Nix 2.34.6, git 2.56.0), from which the tests were written.
