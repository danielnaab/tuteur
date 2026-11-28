---
status: working
---
# Ship code in a kit

Some patterns ship code that runs, not only text that agents read: a command, an agent runner, flows that another
system deploys. The code needs more than a pin. Something builds and runs it, the consumer configures it, and
anything deployed from it stays in step with the pin. This page is the shape that works, taken from meeting-kit,
the first kit to ship an agent runner.

## When to use this

- Your pattern ships a command that consumers run, and it needs configuration that differs per consumer.
- Your pattern renders files that another system deploys from the consumer's checkout (scheduler flows, unit
  files).
- A pattern of rules and docs, or one with a tool that needs no configuration, needs only
  [Write a provider's pattern.nix](write-tuteur-nix.md).

## Before you begin

- A provider with a `pattern.nix` that returns `tools` ([Write a provider's pattern.nix](write-tuteur-nix.md)).
- If consumers run your commands under pot: [Declare kit commands](kit-commands.md).

## The parts

| Concern | Where it lives | Why |
|---|---|---|
| Code, templates, recipes, docs, tests | The kit, at a release tag | Content-neutral and reusable, and tested in the kit's own repository |
| What the consumer is (names, servers, schedules, deployment) | `<kit>.yaml` at the consumer's top | One versioned file per kit, validated strictly by the kit |
| Local prose (rules an agent follows in this consumer) | Markdown files the config names | Read at run time from the consumer and appended to the kit's templates |
| The command | A package in the kit, returned as `tools.<name>` by `pattern.nix` | Built from tuteur's store copy of the pattern alone, so the consumer's own files never enter the Nix store |
| Deployed content | Rendered by `<kit> render` into the consumer's tree, and committed | A kit upgrade or a config change shows up as a diff, and the deploying system reads plain files |
| Operations | `<kit>.just`, or recipes in the kit's `kit` ([kits.just](kit-commands.md)) | One menu in the consumer; the consumer's `just check` runs the kit's check |

## Rules

1. Run and read from the same pin. The command, the docs an agent reads, and the rendered content all come from
   the pattern's commit. Give `render` a `--check` mode, and have the consumer's `just check` run it, so a
   rendered tree that lags the pin or the config fails.
2. Never name a consumer in the kit. Anything specific to one consumer (a person, an organization, a host, a
   calendar) is a config field or a local appendix. Add a test that scans the kit for such terms.
3. Version the config. Give `<kit>.yaml` a `version` field, reject unknown keys, and list every problem at once.
   A change that breaks existing configs bumps `version` and your major version (a new `0.y` before 1.0), and its
   CHANGELOG section says how to migrate ([Ship and take a breaking change](incompatible-change.md)). An old
   `version` fails with a message that points at those steps.
4. Own the rendered tree. `render` writes a folder that carries its marker, removes stale files only there, and
   refuses a folder without the marker. Consumers change the config, never the rendered files. A need the config
   can't express is a new config field, in a minor release.
5. Read run-time inputs from the consumer's checkout, and build-time inputs from the pin. A run reads the config
   and the appendices from the consumer's clone, so content and its rules are always at the same commit.
6. Keep tests in the kit. Consumers get the whole repository, tests included, but run only their own checks: the
   config and the rendered tree.
7. Never rely on mode bits in a pattern. A submodule checkout, a `git archive` and a store copy can each lose the
   executable bit. Build scripts into the package (`pkgs.writeShellApplication`), or run them through their
   interpreter (`bash lib/x.sh`, `bun src/x.ts`).
8. Assert runtime requirements; don't lock them. When your code needs a minimum version of a runtime, check it
   where the code starts and fail with a message that names the version found and the one needed. Don't require
   the consumer's flake to pin the runtime for you; if you pin one, pin it in your own `pattern.nix`, and move it
   only in a release.

## Check it worked

In a consumer that pins the kit:

```
nix build --no-link --print-out-paths .#tools
just check
nix run .#tuteur check
```

`just check` covers the kit's config and its rendered tree; `tuteur check` covers the pin.

## Sources

- [meeting-kit](https://github.com/danielnaab/meeting-kit): `pattern.nix`, `nix/package.nix`, `meeting-kit.just`
  and `docs/executable-kits.md` at v0.6.0, from which these rules were taken (review group D3, 2026-11-09).
- [Write a provider's pattern.nix](write-tuteur-nix.md) and [Files](../reference/files.md#patternnix): the
  `tools` contract.
- [Declare kit commands](kit-commands.md): `kits.just`.
