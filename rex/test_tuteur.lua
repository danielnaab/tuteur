-- Tests for rex/tuteur.lua, with a plain Lua 5.1 (no Rex):
--
--   cd rex && lua test_tuteur.lua        (nix flake check runs it as checks.rex-lua)
--
-- The pure parts directly; the actions against a stub `rex` with the live server's shapes (session.view, the
-- terminal's `process`); and SH under /bin/sh against stub tuteur, nix and pot in a temporary directory, with a PATH
-- of links to the few real tools it needs (sh, git and coreutils), so no tuteur installed on the machine is found.

package.path = "./?.lua;" .. package.path
local tuteur = require("tuteur")

local failures, count = 0, 0
local function test(name, fn)
  count = count + 1
  local ok, err = pcall(fn)
  if ok then
    io.write("ok   ", name, "\n")
  else
    failures = failures + 1
    io.write("FAIL ", name, "\n     ", tostring(err), "\n")
  end
end

local function show(v)
  if type(v) == "table" then
    local parts = {}
    for i, x in ipairs(v) do parts[i] = show(x) end
    return "{" .. table.concat(parts, ", ") .. "}"
  end
  return string.format("%q", tostring(v))
end

local function eq(got, want, what)
  if show(got) ~= show(want) then
    error((what or "value") .. ": got " .. show(got) .. ", want " .. show(want), 2)
  end
end

local function has(s, part, what)
  if not tostring(s):find(part, 1, true) then
    error((what or "output") .. " lacks " .. string.format("%q", part) .. ":\n" .. tostring(s), 2)
  end
end

local function lacks(s, part, what)
  if tostring(s):find(part, 1, true) then
    error((what or "output") .. " has " .. string.format("%q", part) .. ":\n" .. tostring(s), 2)
  end
end

-- Quote one word for /bin/sh.
local function q(s)
  return "'" .. (tostring(s):gsub("'", [['\'']])) .. "'"
end

-- Run a shell command; return its stdout (and stderr) and exit status.
local function sh(cmd)
  local p = assert(io.popen("( " .. cmd .. " ) 2>&1; echo \"rc=$?\""))
  local out = p:read("*a")
  p:close()
  local body, rc = out:match("^(.*)rc=(%d+)\n$")
  return body, tonumber(rc)
end

-- cwd_of

local PROCESS = {
  child = { argv0 = "-zsh", cwd = "/home/fixture/src/shell", name = "zsh", pid = 1 },
  foreground = { argv0 = "vim", cwd = "/home/fixture/src/repo/sub", name = "vim", pid = 2 },
  home = "/home/fixture",
}

test("cwd_of: the foreground process's directory first", function()
  eq(tuteur.cwd_of(PROCESS), "/home/fixture/src/repo/sub")
end)

test("cwd_of: else the terminal's child's (its shell)", function()
  eq(tuteur.cwd_of({ child = { cwd = "/home/fixture/src/shell" }, foreground = { name = "sudo" } }),
    "/home/fixture/src/shell")
end)

test("cwd_of: nil when Rex reports none (another user's process, a block that is not a terminal)", function()
  eq(tuteur.cwd_of({ home = "/home/fixture" }), nil)
  eq(tuteur.cwd_of({ foreground = { cwd = "" } }), nil)
  eq(tuteur.cwd_of(nil), nil)
end)

-- focused_block

local VIEW = {
  active_window_id = "window:b",
  windows = {
    { window_id = "window:a", focused_block_id = "block:a1" },
    { window_id = "window:b", focused_block_id = "block:b2", layers = { { layer_id = "layer:x", focused_block_id = nil } } },
  },
}

test("focused_block: the active window's focused block", function()
  eq(tuteur.focused_block(VIEW), "block:b2")
end)

test("focused_block: nil without an active window or a focused block", function()
  eq(tuteur.focused_block({ active_window_id = "window:z", windows = VIEW.windows }), nil)
  eq(tuteur.focused_block({ active_window_id = "window:a", windows = { { window_id = "window:a" } } }), nil)
  eq(tuteur.focused_block(nil), nil)
end)

-- version_arg

test("version_arg: X.Y.Z and vX.Y.Z, space trimmed", function()
  eq(tuteur.version_arg("1.2.3"), "1.2.3")
  eq(tuteur.version_arg("  v0.5.1 \n"), "v0.5.1")
end)

test("version_arg: anything else is refused with a sentence", function()
  for _, bad in ipairs({ "", "1.2", "v1.2.3-rc1", "1.2.3 4", "; rm -rf /", "latest" }) do
    local v, why = tuteur.version_arg(bad)
    eq(v, nil, bad)
    has(why, "is not a version", bad)
  end
  local v, why = tuteur.version_arg(nil)
  eq(v, nil)
  eq(why, "tuteur: no version given")
end)

-- labels and specs

test("label: the mode and the directory's name", function()
  eq(tuteur.label("upgrade", "/home/fixture/src/repo/"), "tuteur upgrade · repo")
  eq(tuteur.label("patterns", nil), "tuteur patterns")
  eq(tuteur.label("patterns", "/"), "tuteur patterns · /")
end)

test("command: SH with the mode, the directory and the arguments", function()
  eq(tuteur.command("release-check", "/r", { "1.2.3" }), { "/bin/sh", "-c", tuteur.SH, "tuteur", "release-check", "/r", "1.2.3" })
  eq(tuteur.command("patterns", nil), { "/bin/sh", "-c", tuteur.SH, "tuteur", "patterns", "" })
end)

test("layer_spec: a focused floating layer, starting in the directory", function()
  local spec = tuteur.layer_spec("session:s", "patterns", "/home/fixture/src/repo")
  eq(spec.session_id, "session:s")
  eq(spec.focus, true)
  eq(spec.bounds, tuteur.BOUNDS)
  local block = spec.layout.block
  eq(block.flavor, "com.superlogical.terminal.shell")
  eq(block.label, "tuteur patterns · repo")
  eq(block.options.cwd, "/home/fixture/src/repo")
  eq(block.options.exit.on_completion, true)
  eq(block.options.command, { "/bin/sh", "-c", tuteur.SH, "tuteur", "patterns", "/home/fixture/src/repo" })
end)

test("layer_spec: no cwd option without a directory", function()
  eq(tuteur.layer_spec("session:s", "patterns", nil).layout.block.options.cwd, nil)
end)

test("split_spec: beside the focused block, focused", function()
  local spec = tuteur.split_spec("session:s", "block:b2", "upgrade", "/r")
  eq(spec.anchor_id, "block:b2")
  eq(spec.direction, "horizontal")
  eq(spec.side, "after")
  eq(spec.ratio, tuteur.SPLIT_RATIO)
  eq(spec.focus, true)
  eq(spec.layout.block.options.command, { "/bin/sh", "-c", tuteur.SH, "tuteur", "upgrade", "/r" })
  eq(tuteur.split_spec("session:s", nil, "upgrade", "/r").anchor_id, nil)
end)

test("no_prompts: a sentence without rex.ui.input", function()
  eq(tuteur.no_prompts({ input = function() end }), nil)
  has(tuteur.no_prompts(nil), "no prompts")
  has(tuteur.no_prompts({}), "version=X.Y.Z")
end)

-- The actions, against a stub rex.

local function stub_rex(o)
  o = o or {}
  local calls = { actions = {}, layers = {}, splits = {}, block_calls = {}, views = 0 }
  rex = {
    action = function(a) calls.actions[a.name] = a end,
    session = {
      view = function(args)
        calls.views = calls.views + 1
        calls.view_args = args
        return o.view or VIEW
      end,
      new_layer = function(spec)
        calls.layers[#calls.layers + 1] = spec
        return { block_ids = { "block:new" } }
      end,
      new_split = function(spec)
        calls.splits[#calls.splits + 1] = spec
        if o.split_fails then return nil, "no such block" end
        return { block_ids = { "block:new" }, anchor_id = spec.anchor_id }
      end,
    },
    block = {
      call = function(creator, method, args)
        calls.block_calls[#calls.block_calls + 1] = { creator, method, args }
        if o.process_fails then return nil, "not a terminal" end
        return o.process or PROCESS
      end,
    },
    ui = o.ui,
  }
  tuteur.setup()
  return calls
end

test("setup registers four actions in the tuteur category, with no keys", function()
  local calls = stub_rex()
  local names = {}
  for name, a in pairs(calls.actions) do
    names[#names + 1] = name
    eq(a.category, "tuteur", name)
  end
  table.sort(names)
  eq(names, { "tuteur_migrate", "tuteur_patterns", "tuteur_release_check", "tuteur_upgrade" })
  eq(calls.actions.tuteur_patterns.title, "tuteur: Patterns here")
end)

test("Patterns here: ctx.block_id's directory, in a layer", function()
  local calls = stub_rex()
  local r = calls.actions.tuteur_patterns.run({ session_id = "session:s", block_id = "block:a1" })
  eq(calls.views, 0, "session.view calls")
  eq(calls.block_calls[1][1], "com.superlogical.terminal")
  eq(calls.block_calls[1][2], "process")
  eq(calls.block_calls[1][3].block_id, "block:a1")
  eq(calls.block_calls[1][3].session_id, "session:s")
  eq(#calls.layers, 1)
  eq(calls.layers[1].layout.block.options.command[6], "/home/fixture/src/repo/sub")
  eq(r.dir, "/home/fixture/src/repo/sub")
  eq(r.block, "block:new")
end)

test("without ctx.block_id, the active window's focused block", function()
  local calls = stub_rex()
  local r = calls.actions.tuteur_upgrade.run({ session_id = "session:s" })
  eq(calls.views, 1)
  eq(calls.view_args.session_id, "session:s")
  eq(calls.block_calls[1][3].block_id, "block:b2")
  eq(calls.splits[1].anchor_id, "block:b2")
  eq(calls.splits[1].layout.block.options.command[5], "upgrade")
  eq(r.focused, "block:b2")
end)

test("no directory from Rex: the block opens with an empty DIR (SH says so, in $HOME)", function()
  local calls = stub_rex({ process_fails = true })
  calls.actions.tuteur_migrate.run({ session_id = "session:s", block_id = "block:a1" })
  eq(calls.splits[1].layout.block.options.command[6], "")
  eq(calls.splits[1].layout.block.options.cwd, nil)
end)

test("no focused block at all: no process call, an empty DIR, a split beside the active window's focus", function()
  local calls = stub_rex({ view = { active_window_id = "window:z", windows = {} } })
  calls.actions.tuteur_upgrade.run({ session_id = "session:s" })
  eq(#calls.block_calls, 0)
  eq(calls.splits[1].anchor_id, nil)
  eq(calls.splits[1].layout.block.options.command[6], "")
end)

test("a split that fails raises a sentence", function()
  local calls = stub_rex({ split_fails = true })
  local ok, err = pcall(calls.actions.tuteur_upgrade.run, { session_id = "session:s", block_id = "block:a1" })
  eq(ok, false)
  eq(err, "tuteur: could not open a block (no such block)")
end)

test("no session raises a sentence", function()
  local calls = stub_rex()
  local ok, err = pcall(calls.actions.tuteur_patterns.run, {})
  eq(ok, false)
  eq(err, "tuteur: no session to open a block in")
end)

test("Release check: the typed version, trimmed, goes to the block", function()
  local asked
  local calls = stub_rex({ ui = { input = function(o) asked = o; return " v1.2.3 " end } })
  calls.actions.tuteur_release_check.run({ session_id = "session:s", block_id = "block:a1" }, {})
  eq(asked.title, "tuteur release check: version")
  eq(calls.splits[1].layout.block.options.command, { "/bin/sh", "-c", tuteur.SH, "tuteur", "release-check",
    "/home/fixture/src/repo/sub", "v1.2.3" })
end)

test("Release check: the version argument skips the prompt", function()
  local calls = stub_rex({ ui = { input = function() error("asked") end } })
  calls.actions.tuteur_release_check.run({ session_id = "session:s", block_id = "block:a1" }, { version = "0.6.0" })
  eq(calls.splits[1].layout.block.options.command[7], "0.6.0")
end)

test("Release check: cancelled opens nothing; a bad version and no prompts raise", function()
  local calls = stub_rex({ ui = { input = function() return nil, "cancelled" end } })
  eq(calls.actions.tuteur_release_check.run({ session_id = "session:s" }, {}), nil)
  eq(#calls.splits, 0)
  calls = stub_rex({ ui = { input = function() return "next" end } })
  local ok, err = pcall(calls.actions.tuteur_release_check.run, { session_id = "session:s" }, {})
  eq(ok, false)
  has(err, "is not a version")
  calls = stub_rex({ ui = { input = function() return nil, "failed", "boom" end } })
  ok, err = pcall(calls.actions.tuteur_release_check.run, { session_id = "session:s" }, {})
  eq(err, "tuteur: the prompt could not open (failed); pass version=X.Y.Z to the action")
  calls = stub_rex()
  ok, err = pcall(calls.actions.tuteur_release_check.run, { session_id = "session:s" }, nil)
  has(err, "no prompts")
  eq(#calls.splits, 0)
end)

rex = nil

-- SH, under /bin/sh, against stubs.

local tmp = assert(io.popen("mktemp -d")):read("*l")
assert(tmp and tmp:match("^/.+"), "mktemp -d")
local bin, stubs, home = tmp .. "/bin", tmp .. "/stubs", tmp .. "/home"

-- Links to the real tools SH uses, so PATH holds nothing else (no tuteur, nix or pot from the machine).
do
  local _, rc = sh("mkdir -p " .. q(bin) .. " " .. q(stubs) .. " " .. q(home))
  assert(rc == 0)
  for _, tool in ipairs({ "sh", "git", "grep", "head", "uname", "id", "mktemp", "wc", "cat" }) do
    local out, rc2 = sh("p=$(command -v " .. tool .. ") && ln -s \"$p\" " .. q(bin .. "/" .. tool))
    assert(rc2 == 0, "no " .. tool .. ": " .. tostring(out))
  end
end

-- A stub: prints its name and its arguments, each in brackets, on stderr, then runs BODY.
local function stub(name, body)
  local f = assert(io.open(stubs .. "/" .. name, "w"))
  f:write("#!" .. bin .. "/sh\n{ printf '%s' 'stub " .. name .. "'\nfor a in \"$@\"; do printf ' [%s]' \"$a\"; done\necho; } >&2\n"
    .. (body or "") .. "\n")
  f:close()
  assert(select(2, sh("chmod +x " .. q(stubs .. "/" .. name))) == 0)
end

local function unstub(name)
  sh("rm -f " .. q(stubs .. "/" .. name))
end

-- A git repository at DIR (under tmp) with tuteur's patterns README at PATTERNS (or none), and a flake.nix beside it
-- holding FLAKE.
local MARKER = "<!-- managed by tuteur: https://github.com/danielnaab/tuteur -->"
local function repo(dir, patterns, flake)
  local path = tmp .. "/" .. dir
  local cmd = "mkdir -p " .. q(path .. "/sub") .. " && git -C " .. q(path) .. " init -q"
  if patterns then
    local pdir = path .. "/" .. patterns
    cmd = cmd .. " && mkdir -p " .. q(pdir) .. " && printf '%s\\n' " .. q(MARKER) .. " > " .. q(pdir .. "/README.md")
      .. " && git -C " .. q(path) .. " add " .. q(patterns .. "/README.md")
    local fdir = patterns:match("^(.*)/[^/]+$")
    local fpath = fdir and (path .. "/" .. fdir) or path
    if flake then
      cmd = cmd .. " && printf '%s\\n' " .. q(flake) .. " > " .. q(fpath .. "/flake.nix")
    end
  end
  local out, rc = sh(cmd)
  assert(rc == 0, out)
  return path
end

-- Run SH as a block would: MODE DIR ARGS, with stdin INPUT; SHELL is a stub that says it would become a shell.
local function run_sh(mode, dir, args, input)
  stub("fake-shell", "")
  local words = { "/bin/sh", "-c", q(tuteur.SH), "tuteur", q(mode), q(dir or "") }
  for _, a in ipairs(args or {}) do words[#words + 1] = q(a) end
  local env = "env -i HOME=" .. q(home) .. " USER=tuteur-rex-test-nobody PATH=" .. q(stubs .. ":" .. bin)
    .. " SHELL=" .. q(stubs .. "/fake-shell") .. " TMPDIR=" .. q(tmp)
  return sh("printf '%s' " .. q(input or "") .. " | " .. env .. " " .. table.concat(words, " "))
end

local top = repo("top", ".patterns", "{ outputs = inputs: inputs.tuteur.lib.mkFlake { inherit inputs; }; }")
local subflake = repo("subflake", "nix/workspace/.patterns", "{ outputs = inputs: inputs.graft.lib.mkFlake { inherit inputs; dir = \".patterns\"; }; }")
local plain = repo("plain", nil)
local nomk = repo("nomk", ".patterns", "{ outputs = _: { }; }")

test("SH: the repository's own tuteur at the top: nix run TOP#tuteur -- status, then outdated, then Enter", function()
  stub("nix")
  stub("tuteur")
  local out, rc = run_sh("patterns", top .. "/sub", nil, "\n")
  eq(rc, 0, out)
  has(out, "running the repository's own tuteur: nix run '" .. top .. "#tuteur' --")
  has(out, "stub nix [run] [" .. top .. "#tuteur] [--] [status]")
  has(out, "stub nix [run] [" .. top .. "#tuteur] [--] [outdated]")
  lacks(out, "stub tuteur")
  has(out, "Press Enter to close.")
end)

test("SH: a flake in a subdirectory: nix run path:TOP/DIR#tuteur", function()
  stub("nix")
  local out = run_sh("patterns", subflake, nil, "\n")
  has(out, "stub nix [run] [path:" .. subflake .. "/nix/workspace#tuteur] [--] [status]")
end)

test("SH: without nix, tuteur on PATH, and says why", function()
  unstub("nix")
  stub("tuteur")
  local out, rc = run_sh("patterns", top, nil, "\n")
  eq(rc, 0, out)
  has(out, "running tuteur on PATH (" .. stubs .. "/tuteur); not the repository's own: nix is not on PATH")
  has(out, "stub tuteur [status]")
  has(out, "stub tuteur [outdated]")
end)

test("SH: no patterns folder, or a flake without mkFlake: tuteur on PATH", function()
  stub("nix")
  stub("tuteur")
  local out = run_sh("patterns", plain, nil, "\n")
  has(out, "not the repository's own: no patterns folder")
  has(out, "stub tuteur [status]")
  out = run_sh("patterns", nomk, nil, "\n")
  has(out, "not the repository's own: ./flake.nix does not call tuteur's mkFlake")
  lacks(out, "stub nix")
end)

test("SH: no tuteur at all says so, names the host, waits, exits 1", function()
  unstub("nix")
  unstub("tuteur")
  local out, rc = run_sh("patterns", plain, nil, "\n")
  eq(rc, 1, out)
  has(out, "no tuteur to run in " .. plain .. " on ")
  has(out, "no tuteur on PATH")
  has(out, "Press Enter to close.")
end)

test("SH: no directory from Rex: $HOME, said out loud; not a repository: said, and waits", function()
  stub("tuteur")
  local out, rc = run_sh("patterns", "", nil, "\n")
  eq(rc, 1, out)
  has(out, "Rex reported no working directory for the focused pane; using " .. home)
  has(out, home .. " on ")
  has(out, "is not in a git repository")
  has(out, "Press Enter to close.")
  out, rc = run_sh("patterns", tmp .. "/missing", nil, "\n")
  eq(rc, 1, out)
  has(out, "cannot enter " .. tmp .. "/missing")
end)

test("SH upgrade: changelog first; no answer: not upgraded, then a shell", function()
  unstub("nix")
  stub("tuteur")
  local out, rc = run_sh("upgrade", top, nil, "\n")
  eq(rc, 0, out)
  has(out, "stub tuteur [changelog]")
  has(out, "Run tuteur upgrade in " .. top .. "?")
  lacks(out, "stub tuteur [upgrade]")
  has(out, "not upgraded")
  has(out, "this pane is now a shell in " .. top)
  has(out, "stub fake-shell [-i]")
end)

test("SH upgrade: y runs tuteur upgrade, then git status", function()
  stub("tuteur", "[ \"$1\" = upgrade ] && echo changed > upgraded.txt; exit 0")
  local out = run_sh("upgrade", top, nil, "y\n")
  has(out, "stub tuteur [upgrade]")
  has(out, "?? upgraded.txt")
  sh("rm -f " .. q(top .. "/upgraded.txt"))
end)

test("SH migrate: the brief shown; no answer: not dispatched, kept", function()
  stub("tuteur", "[ \"$1\" = migrate ] && echo 'BRIEF: fix the renamed paths'")
  stub("pot")
  local out = run_sh("migrate", top, nil, "\n")
  has(out, "BRIEF: fix the renamed paths")
  has(out, "Hand this brief to an agent in a throwaway clone (pot dispatch --detach claude -p …)? [y/N]")
  has(out, "not dispatched; the brief stays in " .. tmp .. "/tuteur-migrate.")
  lacks(out, "stub pot")
end)

test("SH migrate: y dispatches the brief as one argument, from the top", function()
  stub("tuteur", "[ \"$1\" = migrate ] && printf 'line one\\nline \"two\" $HOME\\n'")
  stub("pot", "pwd >&2; echo 1ac1")
  local out = run_sh("migrate", top .. "/sub", nil, "y\n")
  has(out, "stub pot [dispatch] [--detach] [claude] [-p] [line one\nline \"two\" $HOME]")
  has(out, "\n" .. top .. "\n")
  has(out, "dispatched as run 1ac1: follow it with pot runs 1ac1 --follow; when it ends, pot review 1ac1")
  stub("pot", "exit 1")
  out = run_sh("migrate", top, nil, "y\n")
  has(out, "pot dispatch failed (above); the brief stays in ")
end)

test("SH migrate: y without pot says so", function()
  stub("tuteur", "[ \"$1\" = migrate ] && echo brief")
  unstub("pot")
  local out = run_sh("migrate", top, nil, "y\n")
  has(out, "pot is not on PATH on ")
  has(out, "nothing was dispatched")
end)

test("SH migrate: a failed migrate offers nothing", function()
  stub("tuteur", "[ \"$1\" = migrate ] && exit 1")
  stub("pot")
  local out = run_sh("migrate", top, nil, "y\n")
  has(out, "tuteur migrate failed (above): no brief to hand on")
  lacks(out, "Hand this brief")
  lacks(out, "stub pot")
end)

test("SH release-check: tuteur on PATH first (a repository's own pin may predate release check), then a shell", function()
  stub("nix")
  stub("tuteur")
  local out = run_sh("release-check", top, { "1.2.3" }, "")
  has(out, "first for release check")
  has(out, "stub tuteur [release] [check] [1.2.3]")
  lacks(out, "stub nix")
  has(out, "stub fake-shell [-i]")
end)

test("SH release-check: without tuteur on PATH, the repository's own", function()
  stub("nix")
  unstub("tuteur")
  local out = run_sh("release-check", top, { "1.2.3" }, "")
  has(out, "stub nix [run] [" .. top .. "#tuteur] [--] [release] [check] [1.2.3]")
end)

test("SH: a failed upgrade shows no git status, still a shell; a SHELL that is missing falls back to /bin/sh", function()
  unstub("nix")
  stub("tuteur", "[ \"$1\" = upgrade ] && exit 1; exit 0")
  local out, rc = run_sh("upgrade", top, nil, "y\n")
  has(out, "stub tuteur [upgrade]")
  has(out, "stub fake-shell [-i]")
  out, rc = sh("printf 'echo fell-back\\n' | env -i HOME=" .. q(home) .. " USER=tuteur-rex-test-nobody PATH=" .. q(stubs .. ":" .. bin)
    .. " SHELL=" .. q(stubs .. "/missing-shell") .. " /bin/sh -c " .. q(tuteur.SH) .. " tuteur release-check " .. q(top) .. " 1.2.3")
  has(out, "stub tuteur [release] [check] [1.2.3]")
  has(out, "fell-back")
  eq(rc, 0, out)
end)

test("SH: git missing says so, not 'not a repository'", function()
  local nogit = tmp .. "/nogit"
  sh("mkdir -p " .. q(nogit) .. " && for f in " .. q(bin) .. "/*; do [ \"${f##*/}\" = git ] || ln -s \"$(readlink \"$f\")\" " .. q(nogit) .. "/; done")
  local out, rc = sh("printf '\\n' | env -i HOME=" .. q(home) .. " USER=tuteur-rex-test-nobody PATH=" .. q(stubs .. ":" .. nogit)
    .. " /bin/sh -c " .. q(tuteur.SH) .. " tuteur patterns " .. q(top))
  eq(rc, 1, out)
  has(out, "git is not on PATH on ")
end)

-- Only the directory mktemp made.
if tmp:match("/tmp%.[%w]+$") then sh("rm -rf " .. q(tmp)) end

io.write(string.format("\n%d tests, %d failed\n", count, failures))
os.exit(failures == 0 and 0 or 1)
