<!-- managed by tuteur: https://github.com/danielnaab/tuteur -->
# Patterns

Each folder here is a git submodule: another repository's pattern, at a release tag. Empty folders?
Run `git submodule update --init --recursive` (or `nix run .#tuteur sync`).

- Read them freely. Ask before you edit one: a fix belongs in the provider. See tuteur's "Fix a provider from
  a consumer" guide: edit on a branch, test, build with it (`nix run .#tuteur -- try NAME`, then `nix run .#tuteur -- try --stop`),
  push to the provider, release, then `nix run .#tuteur upgrade NAME`.
- `nix run .#tuteur check` fails until every pattern is clean and at a release tag (or on the branch it follows), and
  while try is on.
- Versions: `nix run .#tuteur outdated`. A development repository may have a pattern follow a branch's signed commits
  instead of its releases (`nix run .#tuteur -- track NAME`, `branch = main` in `.gitmodules`); `nix run .#tuteur -- untrack NAME`
  goes back.

## What each pattern offers

Each pattern's guide says what it ships for this repository (tools, recipes, checks, settings) and
which of its docs to read when. Read a pattern's guide before you use what it ships. Point this repository's
AGENTS.md here, then add its own rules.

- [knowledge-base-kit](knowledge-base-kit/README.md) (it has no USING.md: its README)
