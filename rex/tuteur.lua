-- tuteur's Rex module: the focused repository's patterns, upgrade, migration brief and release check, each in a
-- block on the session's host.
--
--   local ok, tuteur = pcall(require, "tuteur")
--   if ok then tuteur.setup() end            -- the config owns keys; this module binds none
--
-- Guide: docs/guides/rex.md in tuteur's repository. Four actions, in the palette under "tuteur", each acting on the
-- repository of the focused pane (its foreground process's working directory, else its shell's):
--
--   tuteur_patterns       "tuteur: Patterns here"  `tuteur status`, then `tuteur outdated`, in a floating layer;
--                                                  Enter closes it.
--   tuteur_upgrade        "tuteur: Upgrade"        a split: `tuteur changelog` (what upgrade would take), then asks
--                                                  "Run tuteur upgrade …? [y/N]" there, runs `tuteur upgrade` on y,
--                                                  and stays a shell in the repository.
--   tuteur_migrate        "tuteur: Migrate"        a split: `tuteur migrate` (the brief for an upgraded branch),
--                                                  shown, then asks there whether to hand it to
--                                                  `pot dispatch --detach claude -p BRIEF`; stays a shell.
--   tuteur_release_check  "tuteur: Release check…" asks for VERSION (rex.ui.input, or the action's `version`
--                                                  argument), then a split running `tuteur release check VERSION`;
--                                                  stays a shell, where the printed tag steps are typed.
--
-- Ground rules (the Rex modules design, 2026-12-06): an action opens a block on the session's host instead of acting
-- in the background, and authority stays in that terminal: the upgrade and the dispatch happen only on a `y` typed
-- there, never on a rex.ui prompt, and tagging and signing are left to the person in the shell the block becomes.
-- The module reads no tuteur output at all: the blocks show tuteur's own human output, and nothing in the Lua decides
-- on it. So there is no opts.exec: nothing runs on the machine running this file.
--
-- How tuteur runs (SH, in this order, in the repository the focused pane is in):
--   1. The repository's own tuteur, `nix run REF#tuteur --`, as tuteur's own docs tell a consumer to run it: when the
--      repository has tuteur's patterns folder (its README carries tuteur's marker), the flake beside that folder calls
--      mkFlake, and nix is on PATH. REF is the repository's top (a git flake, `nix run .#tuteur`) when the patterns
--      folder is at the top, else `path:TOP/DIR` (a flake in a subdirectory, which copies only that directory).
--   2. `tuteur` on PATH (the Home Manager profiles first), against the focused directory.
--   3. Neither: the block says so, names the host and the directory, and waits for Enter.
--
-- Lua 5.1, as Rex 1.0 runs it. Everything above M.setup is pure (no `rex`), so rex/test_tuteur.lua tests it with a
-- plain interpreter.

local M = { VERSION = 1 }

-- The floating layer's place in its window: x, y, width, height as fractions, as grove's module uses.
M.BOUNDS = { 0.15, 0.10, 0.70, 0.80 }
-- The share the focused pane keeps when a split opens beside it (new_split's `ratio`, the before side's).
M.SPLIT_RATIO = 0.5
-- The terminal block's creator, for its `process` method.
M.TERMINAL = "com.superlogical.terminal"

-- Every block's command: `/bin/sh -c SH tuteur MODE DIR ARGS...`. MODE is patterns, upgrade, migrate or release-check;
-- DIR is the focused pane's working directory on the session's host, or empty when Rex reported none (then $HOME,
-- said out loud). Puts the Home Manager profiles in front of PATH, finds the repository's top, picks how to run
-- tuteur (the order above), says which, and runs MODE.
M.SH = [==[
u=${USER:-$(id -un)}
PATH=/etc/profiles/per-user/$u/bin:$HOME/.nix-profile/bin:$PATH
export PATH
mode=$1
dir=$2
shift 2
host=$(uname -n)
marker='<!-- managed by tuteur: https://github.com/danielnaab/tuteur -->'

say() { printf 'tuteur (rex): %s\n' "$*"; }
pause() { printf '\nPress Enter to close. '; read -r _ || true; }
fail() { say "$*"; pause; exit 1; }
# The block becomes a shell in the repository, for what comes next (commit, tag, pot review).
stay() {
  printf '\ntuteur (rex): this pane is now a shell in %s on %s; exit closes it.\n' "$PWD" "$host"
  # A SHELL missing on this host must not close the pane (and its output) at once: a failed exec ends sh.
  s=${SHELL:-/bin/sh}
  command -v "$s" >/dev/null 2>&1 || s=/bin/sh
  exec "$s" -i
}
yes_typed() {
  read -r ans || ans=
  case $ans in y | Y | yes | Yes | YES) return 0 ;; *) return 1 ;; esac
}

if [ -z "$dir" ]; then
  say "Rex reported no working directory for the focused pane; using $HOME"
  dir=$HOME
fi
cd "$dir" 2>/dev/null || fail "cannot enter $dir on $host"
command -v git >/dev/null 2>&1 || fail "git is not on PATH on $host (/etc/profiles/per-user/$u/bin, ~/.nix-profile/bin)"
top=$(git rev-parse --show-toplevel 2>/dev/null) ||
  fail "$PWD on $host is not in a git repository: focus a pane in one and try again"

# 1. The repository's own tuteur: its patterns folder (tuteur's marker README, as tuteur finds it), the flake beside
# it calling mkFlake, and nix.
ref=
why=
if command -v nix >/dev/null 2>&1; then
  readme=$(git -C "$top" grep -l -F -e "$marker" -- '*/README.md' 2>/dev/null | head -n 1)
  if [ -n "$readme" ]; then
    pdir=${readme%/README.md}
    case $pdir in */*) flake=${pdir%/*} ;; *) flake=. ;; esac
    case $top/$flake in
    *[!A-Za-z0-9._/+~-]*) why="its path has characters a flake reference would need escaped" ;;
    *)
      if ! grep -q mkFlake "$top/$flake/flake.nix" 2>/dev/null; then
        why="$flake/flake.nix does not call tuteur's mkFlake"
      elif [ "$flake" = . ]; then
        ref="$top#tuteur"
      else
        ref="path:$top/$flake#tuteur"
      fi
      ;;
    esac
  else
    why="no patterns folder (no README with tuteur's marker)"
  fi
else
  why="nix is not on PATH"
fi

# release check reads only git, and came in tuteur v0.4.2: a provider's own pin may be older, so tuteur on PATH
# goes first for it.
if [ "$mode" = release-check ] && command -v tuteur >/dev/null 2>&1; then
  how="tuteur on PATH ($(command -v tuteur)), first for release check"
  t() { tuteur "$@"; }
elif [ -n "$ref" ]; then
  how="the repository's own tuteur: nix run '$ref' --"
  t() { nix run "$ref" -- "$@"; }
elif command -v tuteur >/dev/null 2>&1; then
  # 2. tuteur on PATH, against the focused directory (tuteur's -C defaults to it).
  how="tuteur on PATH ($(command -v tuteur)); not the repository's own: $why"
  t() { tuteur "$@"; }
else
  fail "no tuteur to run in $top on $host: not the repository's own ($why), and no tuteur on PATH (/etc/profiles/per-user/$u/bin, ~/.nix-profile/bin)"
fi
say "$top on $host"
say "running $how"
echo

case $mode in
patterns)
  t status
  echo
  t outdated
  pause
  ;;
upgrade)
  say "what tuteur upgrade would take (tuteur changelog):"
  t changelog
  printf '\nRun tuteur upgrade in %s? It moves and stages the pins, and commits nothing. [y/N] ' "$top"
  if yes_typed; then
    if t upgrade; then
      echo
      git -C "$top" status --short
    fi
  else
    say "not upgraded"
  fi
  stay
  ;;
migrate)
  brief=$(mktemp "${TMPDIR:-/tmp}/tuteur-migrate.XXXXXX") || fail "cannot make a temporary file on $host"
  say "tuteur migrate (it may run nix flake check; the brief goes to $brief)"
  if ! t migrate "$@" >"$brief"; then
    say "tuteur migrate failed (above): no brief to hand on"
    stay
  fi
  echo
  cat "$brief"
  printf '\nHand this brief to an agent in a throwaway clone (pot dispatch --detach claude -p …)? [y/N] '
  if yes_typed; then
    if ! command -v pot >/dev/null 2>&1; then
      say "pot is not on PATH on $host, so nothing was dispatched; the brief stays in $brief"
    elif [ "$(wc -c <"$brief")" -gt 100000 ]; then
      say "the brief is over 100000 bytes, too long for one argument: nothing dispatched; it stays in $brief"
    else
      cd "$top" || fail "cannot enter $top"
      say "pot dispatch --detach claude -p BRIEF (in $top; the clone starts at the last commit)"
      # --detach: pot prints the run's id on stdout, how to follow it on stderr, and returns.
      if id=$(pot dispatch --detach claude -p "$(cat "$brief")"); then
        say "dispatched as run $id: follow it with pot runs $id --follow; when it ends, pot review $id"
      else
        say "pot dispatch failed (above); the brief stays in $brief"
      fi
    fi
  else
    say "not dispatched; the brief stays in $brief"
  fi
  stay
  ;;
release-check)
  t release check "$@"
  stay
  ;;
*)
  fail "unknown mode $mode"
  ;;
esac
]==]

-- The modes, the action names and titles that open them, and where each opens.
M.MODES = {
  patterns = { action = "tuteur_patterns", title = "tuteur: Patterns here", place = "layer" },
  upgrade = { action = "tuteur_upgrade", title = "tuteur: Upgrade", place = "split" },
  migrate = { action = "tuteur_migrate", title = "tuteur: Migrate", place = "split" },
  ["release-check"] = { action = "tuteur_release_check", title = "tuteur: Release check…", place = "split" },
}

-- The focused pane's working directory from a terminal's `process` result: the foreground process's, else the
-- terminal's own child's (its shell), else nil.
function M.cwd_of(process)
  if type(process) ~= "table" then return nil end
  for _, key in ipairs({ "foreground", "child" }) do
    local p = process[key]
    if type(p) == "table" and type(p.cwd) == "string" and p.cwd ~= "" then return p.cwd end
  end
  return nil
end

-- The focused block of a session.view result: the active window's focused_block_id, or nil.
function M.focused_block(view)
  if type(view) ~= "table" or type(view.windows) ~= "table" then return nil end
  for _, w in ipairs(view.windows) do
    if type(w) == "table" and w.window_id == view.active_window_id then
      local id = w.focused_block_id
      if type(id) == "string" and id ~= "" then return id end
      return nil
    end
  end
  return nil
end

-- The release check's VERSION from what was typed: X.Y.Z or vX.Y.Z, surrounding space ignored. Returns it, or nil
-- and a sentence. tuteur checks it again.
function M.version_arg(s)
  if type(s) ~= "string" then return nil, "tuteur: no version given" end
  local v = s:match("^%s*(.-)%s*$")
  if v:match("^v?%d+%.%d+%.%d+$") then return v end
  return nil, "tuteur: " .. string.format("%q", v) .. " is not a version (X.Y.Z or vX.Y.Z)"
end

-- The last part of a path, for a label.
function M.basename(path)
  if type(path) ~= "string" or path == "" then return nil end
  local p = path:gsub("/+$", "")
  if p == "" then return "/" end
  return p:match("([^/]+)$") or p
end

-- The block's label: `tuteur MODE · DIRNAME`.
function M.label(mode, dir)
  local name = M.basename(dir)
  return "tuteur " .. mode .. (name and (" · " .. name) or "")
end

-- The block's command: SH with MODE, DIR (or empty) and ARGS.
function M.command(mode, dir, args)
  local command = { "/bin/sh", "-c", M.SH, "tuteur", mode, dir or "" }
  for _, a in ipairs(args or {}) do command[#command + 1] = a end
  return command
end

-- The terminal block both specs place: SH, starting in DIR when there is one, closed when SH ends.
function M.block(mode, dir, args)
  local options = { command = M.command(mode, dir, args), exit = { on_completion = true } }
  if dir ~= nil and dir ~= "" then options.cwd = dir end
  return { block = { flavor = "com.superlogical.terminal.shell", label = M.label(mode, dir), options = options } }
end

-- The argument to rex.session.new_layer: one focused terminal block in a floating layer.
function M.layer_spec(session_id, mode, dir, args)
  return {
    session_id = session_id,
    bounds = { M.BOUNDS[1], M.BOUNDS[2], M.BOUNDS[3], M.BOUNDS[4] },
    focus = true,
    layout = M.block(mode, dir, args),
  }
end

-- The argument to rex.session.new_split: a focused terminal block beside ANCHOR (the focused block), or beside the
-- active window's focused block when there is no anchor.
function M.split_spec(session_id, anchor_id, mode, dir, args)
  local spec = {
    session_id = session_id,
    direction = "horizontal",
    side = "after",
    ratio = M.SPLIT_RATIO,
    focus = true,
    layout = M.block(mode, dir, args),
  }
  if anchor_id ~= nil then spec.anchor_id = anchor_id end
  return spec
end

-- Why the release check cannot ask for VERSION, given `rex.ui`: a sentence when this Rex server has no prompts, nil
-- when it has rex.ui.input.
function M.no_prompts(ui)
  if type(ui) == "table" and ui.input ~= nil then return nil end
  return "tuteur: this Rex server has no prompts (rex.ui); update the Rex server, or pass version=X.Y.Z to the action"
end

-- Below here, everything uses `rex`.

-- The focused pane and its working directory, on the server that owns ctx's session: ctx.block_id (the block the
-- action runs against), else the active window's focused block (session.view); its directory from the terminal's
-- `process` method. Returns block_id (or nil) and dir (or nil when Rex reports none: SH then uses $HOME and says so).
function M.focused(ctx)
  local block_id = ctx.block_id
  if block_id == nil then
    block_id = M.focused_block(rex.session.view({ session_id = ctx.session_id }))
  end
  if block_id == nil then return nil, nil end
  local process = rex.block.call(M.TERMINAL, "process", { session_id = ctx.session_id, block_id = block_id })
  return block_id, M.cwd_of(process)
end

-- Open MODE's block for ctx's session, in the focused pane's directory. Returns what the action returns.
function M.open(ctx, mode, args)
  if ctx == nil or ctx.session_id == nil then
    error("tuteur: no session to open a block in", 0)
  end
  local block_id, dir = M.focused(ctx)
  local r, err
  if M.MODES[mode].place == "layer" then
    r, err = rex.session.new_layer(M.layer_spec(ctx.session_id, mode, dir, args))
  else
    r, err = rex.session.new_split(M.split_spec(ctx.session_id, block_id, mode, dir, args))
  end
  if r == nil then
    error("tuteur: could not open a block (" .. tostring(err) .. ")", 0)
  end
  return { mode = mode, dir = dir, focused = block_id, block = type(r.block_ids) == "table" and r.block_ids[1] or nil }
end

-- Register the actions. opts is accepted for the shape grove's module has; nothing in it is read yet.
function M.setup(_opts)

  rex.action {
    name = M.MODES.patterns.action,
    title = M.MODES.patterns.title,
    description = "tuteur status and tuteur outdated for the focused pane's repository, in a floating pane",
    category = "tuteur",
    keywords = "tuteur patterns pins status outdated submodules",
    run = function(ctx) return M.open(ctx, "patterns") end,
  }

  rex.action {
    name = M.MODES.upgrade.action,
    title = M.MODES.upgrade.title,
    description = "tuteur changelog, then tuteur upgrade on a y typed in the pane, in a split beside the focused pane",
    category = "tuteur",
    keywords = "tuteur upgrade changelog pins patterns",
    run = function(ctx) return M.open(ctx, "upgrade") end,
  }

  rex.action {
    name = M.MODES.migrate.action,
    title = M.MODES.migrate.title,
    description = "tuteur migrate's brief for this upgraded branch, then pot dispatch --detach claude -p on a y typed in the pane",
    category = "tuteur",
    keywords = "tuteur migrate brief upgrade breaking pot dispatch agent",
    run = function(ctx) return M.open(ctx, "migrate") end,
  }

  rex.action {
    name = M.MODES["release-check"].action,
    title = M.MODES["release-check"].title,
    description = "tuteur release check VERSION in a split; tag and sign there",
    category = "tuteur",
    keywords = "tuteur release check version tag publish",
    args = { version = "string?" },
    run = function(ctx, args)
      local typed = type(args) == "table" and args.version or nil
      if typed == nil then
        local missing = M.no_prompts(rex.ui)
        if missing ~= nil then error(missing, 0) end
        local why
        typed, why = rex.ui.input { title = "tuteur release check: version", placeholder = "1.2.3 or v1.2.3" }
        if typed == nil then
          if why ~= nil and why ~= "cancelled" and why ~= "timeout" then
            error("tuteur: the prompt could not open (" .. tostring(why) .. "); pass version=X.Y.Z to the action", 0)
          end
          return nil
        end
      end
      local version, bad = M.version_arg(typed)
      if version == nil then error(bad, 0) end
      return M.open(ctx, "release-check", { version })
    end,
  }

  return M
end

return M
