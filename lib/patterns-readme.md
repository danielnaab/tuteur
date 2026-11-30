<!-- managed by tuteur: https://github.com/danielnaab/tuteur -->
# Patterns

Each folder here is a git submodule: another repository's pattern, at a release tag. Empty folders?
Run `git submodule update --init --recursive` (or `@RUN@ sync`).

- Read them freely. Ask before you edit one: a fix belongs in the provider. See tuteur's "Fix a provider from
  a consumer" guide: edit on a branch, test, build with it (`@RUN@ -- try NAME`, then `@RUN@ -- try --stop`),
  push to the provider, release, then `@RUN@ upgrade NAME`.
- `@RUN@ check` fails until every pattern is clean and at a release tag (or on the branch it follows), and
  while try is on.
- Versions: `@RUN@ outdated`. A development repository may have a pattern follow a branch's signed commits
  instead of its releases (`@RUN@ -- track NAME`, `branch = main` in `.gitmodules`); `@RUN@ -- untrack NAME`
  goes back.
