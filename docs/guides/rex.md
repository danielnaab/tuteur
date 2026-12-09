---
status: draft
---
# Use tuteur from Rex

tuteur ships a module for [Rex](https://www.superlogical.com/rex), Superlogical's terminal, in
[`rex/tuteur.lua`](../../rex/tuteur.lua). tuteur's package (`packages.<system>.default`) installs it as
`share/rex/tuteur.lua`. It adds four actions to Rex's command palette, under **tuteur**. Each one acts on the
repository of the focused pane and opens a block on the session's host:

| action | title | what it does |
|---|---|---|
| `tuteur_patterns` | tuteur: Patterns here | `tuteur status`, then `tuteur outdated`, in a floating pane. Enter closes it |
| `tuteur_upgrade` | tuteur: Upgrade | In a split: `tuteur changelog` (what an upgrade would take), then asks `Run tuteur upgrade in TOP? … [y/N]`. On `y`, `tuteur upgrade` and `git status --short`. Then the pane is a shell in the repository |
| `tuteur_migrate` | tuteur: Migrate | In a split: `tuteur migrate`, the brief for an upgraded branch, shown in full. Then asks `Hand this brief to an agent in a throwaway clone (pot dispatch --detach claude -p …)? [y/N]`. On `y`, `pot dispatch --detach claude -p BRIEF`, which returns at once with the run's id; the pane says how to follow and review it. Then a shell |
| `tuteur_release_check` | tuteur: Release check… | Asks for the version in Rex's palette, then runs `tuteur release check VERSION` in a split. Then a shell, where you type the tag steps it printed |

## Before you begin

- A Rex server with prompts (Rex 1.0.1 has them) for **Release check…**; the other actions need none.
- tuteur's package on each machine whose Rex runs actions: the machine with the session's server, and the Mac whose
  app you use, because Rex for Mac runs actions from the Mac's own config.

## Install

1. **Install tuteur's package.** With `inputs.tuteur.packages.${system}.default` in `home.packages`, the module is
   at `~/.nix-profile/share/rex/tuteur.lua` (standalone Home Manager) or
   `/etc/profiles/per-user/$USER/share/rex/tuteur.lua` (the nix-darwin or NixOS module).

2. **Load it from `~/.config/rex/init.lua`**, guarded, so a machine without it still loads its config, and a
   broken module still reports its error. Put the profiles' `share/rex` on `package.path` once, as for grove's
   module:

   ```lua
   do
     local home, user = os.getenv("HOME") or "", os.getenv("USER") or ""
     package.path = "/etc/profiles/per-user/" .. user .. "/share/rex/?.lua;"
       .. home .. "/.nix-profile/share/rex/?.lua;" .. package.path
   end
   local tuteur_ok, tuteur = pcall(require, "tuteur")
   if tuteur_ok then
     tuteur.setup()
   elseif not tostring(tuteur):find("module '?tuteur'? not found") then
     error(tuteur, 0)
   end
   ```

   The module binds no keys. Bind an action yourself if you want it on one, for example
   `rex.bind("ctrl+cmd+u", "tuteur_patterns")`.

3. Reload Rex's config (`rex config reload`), then open the palette and type `tuteur`.

## How it works

### Which repository

The focused repository is the git repository of the focused pane's working directory. The module asks Rex, on the
server that owns the session:

1. The pane: the block the action runs against (`ctx.block_id`), or else the active window's focused block
   (`session.view`).
2. Its directory: the terminal's `process` method, the foreground process's `cwd` first, then the terminal's own
   child's (its shell's).

If Rex reports no directory (the pane is not a terminal, or its process belongs to another user), the block starts
in your home directory and says so. The block then runs `git rev-parse --show-toplevel` there. Outside a git
repository it says so and waits for Enter.

### How tuteur is run

The block's script tries these, in order, and prints which one it took and why it passed over the first:

1. **The repository's own tuteur**, the version the repository pins, run as its docs tell you to run it:
   `nix run TOP#tuteur -- COMMAND` (the same as `nix run .#tuteur` at the top), or
   `nix run 'path:TOP/DIR#tuteur' -- COMMAND` for a flake in a subdirectory
   ([Keep private files out of the Nix store](flake-in-a-subdirectory.md)). The script uses it when all of these
   hold:
   - the repository has tuteur's patterns folder: a tracked `*/README.md` with tuteur's marker, found as tuteur
     finds it;
   - the `flake.nix` beside that folder calls `mkFlake`;
   - `nix` is on `PATH`;
   - the path holds only letters, digits and `. _ / + ~ -` (anything else might need escaping in a flake
     reference).
2. **`tuteur` on `PATH`**, with the Home Manager profiles first, run in the focused directory: tuteur reads the
   repository as data, so it works in any checkout, at the version installed.
3. **Neither**: the block says that there is no tuteur to run, names the host and the repository, and waits for
   Enter.

**Release check** takes `tuteur` on `PATH` first, then the repository's own: `release check` reads only git, and
came in tuteur v0.4.2, so a provider whose own flake pins an older tuteur would not have it.

For example, in a repository at `~/src/notes` whose flake is `nix/workspace`, it runs
`nix run 'path:/home/you/src/notes/nix/workspace#tuteur' --`. In a repository without patterns, it runs `tuteur`
from `PATH`, which says there are none.

### Confirmation stays in the terminal

Each action opens a block, and nothing runs in the background. Every step that changes something waits for an
answer that you type in that block, never a Rex button or prompt:

- **Upgrade** runs `tuteur upgrade` only on `y`. Any other answer, or Enter, upgrades nothing. `tuteur upgrade`
  moves and stages the pins, and commits nothing; commit in the shell the pane becomes.
- **Migrate** dispatches only on `y`. The brief is written to a temporary file (`$TMPDIR/tuteur-migrate.XXXXXX`, or
  `/tmp`), whose path the block prints, and passed to pot as one argument: `pot dispatch --detach claude -p "$(cat FILE)"`,
  run from the repository's top. `--detach` (a dispatch flag, before the command) makes pot return at once: it
  prints the run's id, and the pane says how to follow it (`pot runs ID --follow`) and, when it ends, review it
  (`pot review ID`, then `--fetch` or `--discard`, typed by you). pot starts the clone at the last commit, so commit
  the upgrade first. A brief
  over 100,000 bytes is not dispatched, because Linux limits one argument to 128 KiB; the block says so and keeps
  the file.
- **Release check** only checks. When the commit is ready, `tuteur release check` prints the steps that tag and
  publish it (`git tag -s`, `git tag -v`, `git push`, `tuteur release verify`). You type them in the shell the
  pane becomes.

The palette's version prompt is not a confirmation: it only fills in `VERSION`, which must look like `X.Y.Z` or
`vX.Y.Z`. In a `rex do` script, where Rex has no prompts, pass it as the action's argument:
`rex do tuteur_release_check version=1.2.3`.

tuteur does not depend on pot. **Migrate** runs `pot` when it is on `PATH`, and otherwise says so and keeps the
brief.

### Why Upgrade shows the changelog first

`tuteur changelog` lists what an upgrade would take, between each pin and its target. After `tuteur upgrade`, the
pins are at their targets, and `changelog` says `up to date`. So the block shows it before it asks.

## Where things run

The blocks run on the server that owns the session, so on a session that lives on another host, tuteur runs
there, without ssh. The module runs no command itself: it reads the pane and its directory through Rex's API, which
goes to the session's server too. So, unlike grove's module, it has no `exec` option, and it works the same from
Rex for Mac as from the server's own config.

The block's command is a `/bin/sh` script (`tuteur.SH`) that puts `/etc/profiles/per-user/$USER/bin` and
`~/.nix-profile/bin` before the block's `PATH`, so tuteur, nix and pot are found where Home Manager installs them.
The shell a block becomes is `$SHELL`, or `/bin/sh` when `$SHELL` is not on that host.

## The module's API

`require("tuteur")` returns a table:

| name | what it is |
|---|---|
| `setup(opts)` | registers the four actions; returns the module. `opts` is accepted and not read yet |
| `open(ctx, mode, args)` | opens `mode`'s block (`patterns`, `upgrade`, `migrate`, `release-check`) for an action's `ctx`; returns `{ mode, dir, focused, block }` |
| `focused(ctx)` | the focused block's id and its working directory, or `nil` for either |
| `cwd_of`, `focused_block`, `version_arg`, `basename`, `label`, `command`, `block`, `layer_spec`, `split_spec`, `no_prompts` | the pure parts, without `rex`, tested in `rex/test_tuteur.lua` |
| `SH`, `MODES`, `BOUNDS`, `SPLIT_RATIO`, `TERMINAL`, `VERSION` | the block's `/bin/sh` script; each mode's action, title and place (`layer` or `split`); the floating pane's `{ x, y, width, height }`; the split's ratio (0.5); the terminal block's creator; the module's version |

The module is Lua 5.1, as Rex 1.0 runs it. `nix flake check` runs its tests (`checks.rex-lua`): the pure parts, the
actions against a stub `rex` shaped like Rex 1.0.1's replies, and `SH` under `/bin/sh` against stub `tuteur`, `nix`
and `pot`, then `shellcheck` of `SH`.

## If something goes wrong

- **`tuteur: this Rex server has no prompts (rex.ui)`** from **Release check…**. The server predates prompts. Update
  it, or run the action with `version=X.Y.Z`. **`the prompt could not open (unsupported)`** is the same from a
  `rex do` script, where Rex has no prompts.
- **`git is not on PATH`** in the block. The block's `PATH` is the session server's plus the Home Manager
  profiles; install git in one of them.
- **`not the repository's own: …`** in the block. The script fell back to `tuteur` on `PATH`, whose version may
  differ from the repository's pin. The reason names what was missing.
- **`nix run` fails before tuteur runs.** For example, a gitlink at a commit that its provider's remote lacks
  stops `nix run .#tuteur` ([The tuteur command](../reference/commands.md#the-tuteur-command)). Run
  `tuteur COMMAND -C .` in the shell instead.

## Sources

- [rex/tuteur.lua](../../rex/tuteur.lua) and [rex/test_tuteur.lua](../../rex/test_tuteur.lua)
- "Rex modules from the tools: a roadmap addition (2026-12-06)", potting-shed notebook,
  records/sessions/2026-12/2026-12-06-axel-and-rex-agents/rex-modules.md: tuteur's part and the ground rules
- grove's Rex module and its guide, docs/guides/rex.md in [grove](https://github.com/danielnaab/grove): the shape
  this module follows
- Rex Lua reference, https://www.superlogical.com/rex/docs/reference/lua.md (`rex.action`, `rex.ui.input`,
  `rex.block.call`, Where Lua Runs), and `rex api describe session.new_split` and the terminal's `process` method on
  Rex 1.0.1, platform-vm, 2026-12-08
- pot's [Work in a clone](https://github.com/danielnaab/pot/blob/main/docs/guides/dispatch.md) guide:
  `pot dispatch [--detach] CMD`, `-p`, the run's id on stdout, the clone at the last commit
- [lib/common.sh](../../lib/common.sh): how tuteur finds the patterns folder and its flake
