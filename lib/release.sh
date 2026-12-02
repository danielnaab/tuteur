#!/usr/bin/env bash
# release.sh verify|check: a provider's release, in its own checkout (check: below, before the tag).
#
# release.sh verify [-C REPO] [--signers FILE] [--branch NAME] [--json] TAG: a provider's release, checked in its own
# checkout. Each fact is pass, fail or unknown (with a reason), and --json prints them as release/1
# (contracts/release-1.md):
#
#   signature  TAG is annotated and signed, and its signature verifies against an ssh allowed signers file:
#              FILE, else .forgejo/allowed_signers as the release branch has it (never the tag's own: a tag can't
#              vouch for itself); unknown when there is neither. Reports the principal and its class.
#   branch     the release branch (NAME, default main: refs/heads/NAME, else refs/remotes/origin/NAME) contains
#              the tag's commit.
#   mirrors    each remote has the tag, at the same tag object; unknown for a remote that can't be listed.
#   nar_hash   the NAR hash (SRI) of the tag's `git archive`, under the repository's export rules (what a
#              github: input, or a git input with exportIgnore, locks) and without them (a git input's whole
#              tree): common.sh's archive_hash, which tuteur check compares pins with.
#
# Exit 0: every fact passes; 1: one fails, or the repository or TAG can't be read; 2: a usage error; 3: none
# fails, and one is unknown. It reads git objects and the signers file as data, and runs nothing from the repository.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source-path=SCRIPTDIR source=common.sh
. "$here/common.sh"

USAGE="usage: tuteur release verify [-C REPO] [--signers FILE] [--branch NAME] [--json] TAG"
usage_error() { echo "tuteur: $*" >&2; echo "$USAGE" >&2; exit 2; }

# fact STATUS DETAIL REASON [EXTRA_JSON]: a fact's JSON object; REASON empty is null
fact() {
  local x=${3:-}
  [ -n "$x" ] || x='{}'
  jq -n -c --arg s "$1" --arg r "$2" --argjson x "$x" '{status: $s, reason: (if $r == "" then null else $r end)} + $x'
}
# worst STATUS...: fail over unknown over pass
worst() {
  local s w=pass
  for s in "$@"; do
    case $s in fail) w=fail ;; unknown) [ "$w" = fail ] || w=unknown ;; esac
  done
  echo "$w"
}

# signature_fact TAG SIGNERS_FILE SIGNERS_FROM: SIGNERS_FILE empty when there is none
signature_fact() {
  local tag=$1 file=$2 from=$3 who rc
  if [ "$(git cat-file -t "refs/tags/$tag")" != tag ]; then
    fact fail "$tag is a lightweight tag: a release tag is annotated and signed (git tag -s)" \
      "$(jq -n -c --arg f "$from" '{signed: false, principal: null, class: null, signers: (if $f == "" then null else $f end)}')"
    return
  fi
  if [ -z "$file" ]; then
    # verify against nothing: tells signed from unsigned, credits no one
    : > "$TUTEUR_TMP/no-signers"
    file=$TUTEUR_TMP/no-signers
  fi
  rc=0
  who=$(tag_signer "$file" "refs/tags/$tag") || rc=$?
  local x
  case $rc in
    0) x=$(jq -n -c --arg w "$who" --arg c "$(signer_class "$who")" --arg f "$from" '{signed: true, principal: $w, class: $c, signers: $f}')
       fact pass "" "$x" ;;
    1) fact fail "$tag is annotated but unsigned" \
         "$(jq -n -c --arg f "$from" '{signed: false, principal: null, class: null, signers: (if $f == "" then null else $f end)}')" ;;
    *) x=$(jq -n -c --arg f "$from" '{signed: true, principal: null, class: null, signers: (if $f == "" then null else $f end)}')
       if [ "$file" = "$TUTEUR_TMP/no-signers" ]; then
         fact unknown "no signers file: no --signers, and no .forgejo/allowed_signers on the release branch" "$x"
       else
         fact fail "$tag's signature does not verify against $from (an unknown key, a bad, expired or revoked signature, or not ssh)" "$x"
       fi ;;
  esac
}

# branch_fact COMMIT NAME: the release branch contains COMMIT
branch_fact() {
  local commit=$1 name=$2 ref="" head x
  for ref in "refs/heads/$name" "refs/remotes/origin/$name"; do
    head=$(git rev-parse -q --verify "$ref^{commit}") && break
    ref=""
  done
  if [ -z "$ref" ]; then
    fact fail "no branch $name here (refs/heads/$name or refs/remotes/origin/$name)" \
      "$(jq -n -c --arg n "$name" '{name: $n, ref: null, head: null}')"
    return
  fi
  x=$(jq -n -c --arg n "$name" --arg r "$ref" --arg h "$head" '{name: $n, ref: $r, head: $h}')
  if git merge-base --is-ancestor "$commit" "$head" 2>/dev/null; then
    fact pass "" "$x"
  else
    fact fail "$ref (${head:0:7}) does not contain the tag's commit ${commit:0:7}" "$x"
  fi
}

# mirror_fact NAME TAG OBJECT COMMIT: remote NAME has TAG at OBJECT (the same tag object, so the same signature)
mirror_fact() {
  local name=$1 tag=$2 object=$3 commit=$4 url shown out robj="" rcommit="" x
  url=$(git remote get-url "$name" 2>/dev/null) || url=""
  # what is printed never carries an http(s) URL's credentials (a token in the remote's URL); git still uses them
  shown=$(sed -E 's#^(https?://)[^/@]*@#\1#' <<<"$url")
  if [ -z "$url" ]; then
    fact unknown "remote $name has no URL" "$(jq -n -c --arg n "$name" '{name: $n, url: null, object: null, commit: null}')"
    return
  fi
  if [ -n "${POT:-}" ] && ! pot_reaches "$url"; then
    fact unknown "$shown is not reachable from this pot run" "$(jq -n -c --arg n "$name" --arg u "$shown" '{name: $n, url: $u, object: null, commit: null}')"
    return
  fi
  if ! out=$(GIT_TERMINAL_PROMPT=0 git ls-remote -- "$url" "refs/tags/$tag" "refs/tags/$tag^{}" 2>&1); then
    fact unknown "can't list tags at $shown: $(grep -m1 . <<<"$out" | sed -E 's#(https?://)[^/@ ]*@#\1#g')" \
      "$(jq -n -c --arg n "$name" --arg u "$shown" '{name: $n, url: $u, object: null, commit: null}')"
    return
  fi
  robj=$(awk -v r="refs/tags/$tag" '$2 == r { print $1 }' <<<"$out")
  rcommit=$(awk -v r="refs/tags/$tag^{}" '$2 == r { print $1 }' <<<"$out")
  [ -n "$rcommit" ] || rcommit=$robj
  x=$(jq -n -c --arg n "$name" --arg u "$shown" --arg o "$robj" --arg c "$rcommit" \
    '{name: $n, url: $u, object: (if $o == "" then null else $o end), commit: (if $c == "" then null else $c end)}')
  if [ -z "$robj" ]; then
    fact fail "$name has no tag $tag" "$x"
  elif [ "$rcommit" != "$commit" ]; then
    fact fail "$name's $tag is at ${rcommit:0:7}, not ${commit:0:7}" "$x"
  elif [ "$robj" != "$object" ]; then
    fact fail "$name's $tag is another tag object (${robj:0:7}, here ${object:0:7}) at the same commit: re-tagged, or re-signed" "$x"
  else
    fact pass "" "$x"
  fi
}

# nar_fact TAG COMMIT: the NAR hashes of TAG's git archive, from this checkout (archive_hash)
nar_fact() {
  local tag=$1 commit=$2 ex tr err
  if ! ex=$(archive_hash "$TOP" "$tag" "$commit" 1 2>"$TUTEUR_TMP/nar.err") \
     || ! tr=$(archive_hash "$TOP" "$tag" "$commit" 2>"$TUTEUR_TMP/nar.err"); then
    err=$(tail -1 "$TUTEUR_TMP/nar.err")
    fact unknown "can't hash $tag's git archive${err:+: $err}" '{"export": null, "tree": null}'
    return
  fi
  fact pass "" "$(jq -n -c --arg e "$ex" --arg t "$tr" '{export: $e, tree: $t}')"
}

text() {
  jq -r 'def pad(n): (. + "            ")[0:n];
    def line(k; v): "  \(k | pad(10)) \(.status | pad(8)) \(v)\(if .reason then ": \(.reason)" else "" end)";
    "tuteur: release \(.tag): tag \(.object // "-" | .[0:7]) -> commit \(.commit[0:7])",
    (.signature | line("signature"; if .principal then "signed by \(.principal) (\(.class)), against \(.signers)" elif .signers then "against \(.signers)" elif .signed then "signed" else "unsigned" end)),
    (.branch | line("branch"; "\(.ref // .name)\(if .head then " (\(.head[0:7]))" else "" end)")),
    (.mirrors.remotes[] | line("mirror"; "\(.name) \(.url // "")")),
    (if .mirrors.remotes == [] then (.mirrors | line("mirror"; "-")) else empty end),
    (.nar_hash | line("narHash"; if .export then "\(.export) (git archive); \(.tree) (whole tree)" else "-" end)),
    "tuteur: release \(.tag): \(.result)"'
}

cmd_verify() {
  local repo="" json="" signers="" branch=main tag="" object commit file="" from="" s b m n r rs=() st report
  while [ $# -gt 0 ]; do
    case $1 in
      -C) { [ $# -ge 2 ] && [ -n "$2" ]; } || usage_error "-C needs a repository"; repo=$2; shift 2 ;;
      --signers) { [ $# -ge 2 ] && [ -n "$2" ]; } || usage_error "--signers needs a file"; signers=$2; shift 2 ;;
      --branch) { [ $# -ge 2 ] && [ -n "$2" ]; } || usage_error "--branch needs a branch name"; branch=$2; shift 2 ;;
      --json) json=1; shift ;;
      --) shift ;;
      -h|--help) echo "$USAGE: a release's signature, branch, mirrors and git archive hash; release/1 with --json"; exit 0 ;;
      -*) usage_error "unknown option $1" ;;
      *) [ -z "$tag" ] || usage_error "release verify takes one tag (also: $1)"; tag=$1; shift ;;
    esac
  done
  [ -n "$tag" ] || usage_error "release verify needs a tag"
  # --signers is read before cd: relative to where tuteur runs
  if [ -n "$signers" ]; then
    [ -f "$signers" ] || die "no signers file $signers"
    file=$(cd "$(dirname "$signers")" && pwd -P)/$(basename "$signers")
    from=$file
  fi
  if [ -n "$repo" ]; then cd "$repo" || die "can't cd to $repo"; fi
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not inside a git work tree: $(pwd)"
  TOP=$(git rev-parse --show-toplevel)
  cd "$TOP"
  object=$(git rev-parse -q --verify "refs/tags/$tag") || die "no tag $tag in $TOP"
  commit=$(git rev-parse -q --verify "refs/tags/$tag^{commit}") || die "tag $tag in $TOP is not a commit's"

  if [ -z "$file" ]; then
    for r in "refs/heads/$branch" "refs/remotes/origin/$branch"; do
      git rev-parse -q --verify "$r^{commit}" >/dev/null || continue
      if git show "$r:.forgejo/allowed_signers" > "$TUTEUR_TMP/allowed_signers" 2>/dev/null; then
        file=$TUTEUR_TMP/allowed_signers from="$r:.forgejo/allowed_signers"
      fi
      break
    done
  fi

  s=$(signature_fact "$tag" "$file" "$from")
  b=$(branch_fact "$commit" "$branch")
  rs=()
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    rs+=("$(mirror_fact "$r" "$tag" "$object" "$commit")")
  done < <(git remote)
  if [ ${#rs[@]} -eq 0 ]; then
    m=$(fact unknown "no remotes: nowhere it is published" '{"remotes": []}')
  else
    # shellcheck disable=SC2046 # one word per status
    st=$(worst $(printf '%s\n' "${rs[@]}" | jq -r .status))
    m=$(printf '%s\n' "${rs[@]}" | jq -s -c --arg s "$st" \
      '{status: $s, reason: (if $s == "pass" then null else [.[] | .reason // empty] | join("; ") end), remotes: map({name, url, object, commit, status, reason})}')
  fi
  n=$(nar_fact "$tag" "$commit")
  # shellcheck disable=SC2046 # one word per status
  st=$(worst $(jq -r .status <<<"$s"$'\n'"$b"$'\n'"$m"$'\n'"$n"))
  if [ "$object" = "$commit" ]; then object=""; fi
  report=$(jq -n -c --arg repo "$TOP" --arg tag "$tag" --arg o "$object" --arg c "$commit" --arg st "$st" \
    --argjson s "$s" --argjson b "$b" --argjson m "$m" --argjson n "$n" \
    '{version: 1, repo: $repo, tag: $tag, object: (if $o == "" then null else $o end), commit: $c, result: $st,
      signature: $s, branch: $b, mirrors: $m, nar_hash: $n}')
  if [ -n "$json" ]; then jq . <<<"$report"; else text <<<"$report"; fi
  case $st in pass) exit 0 ;; fail) exit 1 ;; *) exit 3 ;; esac
}

# --- release check -------------------------------------------------------------------------------
# check [-C REPO] [--branch NAME] [--json] VERSION [COMMIT]: whether COMMIT (default: the default branch's head, as
# the publishing remote has it) is ready to be tagged as release VERSION. Read-only: it reads git objects, the
# local tags and each remote's tags (git ls-remote), and runs nothing from the repository. Each rule is pass, fail,
# unknown or skip (it does not apply), with a reason; --json prints release-check/1 (contracts/release-check-1.md),
# and when the commit is ready, the steps that tag and publish it (sign, check the signature, push, verify the
# release), which tuteur prints and never runs.
#
#   tag           no tag of this release (vX.Y.Z or X.Y.Z) here or on any remote: tags never move
#   branch        the default branch (--branch NAME), as the publishing remote has it, contains the commit
#   changelog     CHANGELOG.md at the commit has the release's `## vX.Y.Z` (or `## X.Y.Z`, `## [X.Y.Z]`) section
#   version_file  release.json at the commit, when there is one, names a file whose version is the release's
#   descends      the commit descends from the previous release (the newest older version tag here)
#   docs          no Markdown file at the commit but CHANGELOG.md names the previous release as NAME/PREV or NAME@PREV
#
# Exit 0: ready (every rule passes or is skipped); 1: a rule fails, or the repository or commit can't be read;
# 2: a usage error; 3: none fails, and one is unknown.

CHECK_USAGE="usage: tuteur release check [-C REPO] [--branch NAME] [--json] VERSION [COMMIT]"
check_usage_error() { echo "tuteur: $*" >&2; echo "$CHECK_USAGE" >&2; exit 2; }

# rule STATUS REASON EXTRA_JSON: a rule's JSON object; REASON empty is null
rule() { jq -n -c --arg s "$1" --arg r "$2" --argjson x "$3" '{status: $s, reason: (if $r == "" then null else $r end)} + $x'; }
# shown URL: URL without an http(s) URL's credentials
shown_url() { sed -E 's#^(https?://)[^/@]*@#\1#' <<<"$1"; }
# json_array WORD...: the words as a JSON array of strings (jq's --args would read a word like --json as an option)
json_array() { if [ $# -eq 0 ]; then echo '[]'; else printf '%s\n' "$@" | jq -R . | jq -s -c .; fi; }
# ere TEXT: TEXT, escaped for an extended regular expression
ere() { sed -E 's/[][\.*^$+?(){}|/]/\\&/g' <<<"$1"; }

# tag_remote_rule NAME V: remote NAME has no tag vV or V
tag_remote_rule() {
  local name=$1 v=$2 url shown out hits
  url=$(git remote get-url "$name" 2>/dev/null) || url=""
  shown=$(shown_url "$url")
  if [ -z "$url" ]; then
    rule unknown "remote $name has no URL" "$(jq -n -c --arg n "$name" '{name: $n, url: null}')"; return
  fi
  local x
  x=$(jq -n -c --arg n "$name" --arg u "$shown" '{name: $n, url: $u}')
  if [ -n "${POT:-}" ] && ! pot_reaches "$url"; then
    rule unknown "$shown is not reachable from this pot run" "$x"; return
  fi
  if ! out=$(GIT_TERMINAL_PROMPT=0 git -c http.extraHeader= ls-remote -- "$url" "refs/tags/v$v" "refs/tags/$v" 2>&1); then
    rule unknown "can't list tags at $shown: $(grep -m1 . <<<"$out" | sed -E 's#(https?://)[^/@ ]*@#\1#g')" "$x"; return
  fi
  hits=$(awk '$2 ~ /^refs\/tags\// && $2 !~ /\^\{\}$/ { printf "%s%s (%s)", (n++ ? ", " : ""), substr($2, 11), substr($1, 1, 7) }' <<<"$out")
  if [ -n "$hits" ]; then
    rule fail "$name has $hits" "$x"
  else
    rule pass "" "$x"
  fi
}

# changelog_section V: from a CHANGELOG.md on stdin, the release's section, heading included, to the next `## `
# heading; trailing blank lines and trailing white space dropped, and one newline after (asst's digest, the same)
changelog_section() {
  awk -v v="$1" '
    function heading(l,  r) {
      if (substr(l, 1, 3) != "## ") return 0
      r = substr(l, 4); sub(/^\[/, "", r); sub(/^v/, "", r)
      if (substr(r, 1, length(v)) != v) return 0
      r = substr(r, length(v) + 1)
      return r == "" || r ~ /^[ \]]/
    }
    { sub(/\r$/, "") }
    !on && heading($0) { on = 1; n = 0; lines[n++] = $0; next }
    on && /^## / { exit }
    on { lines[n++] = $0 }
    END {
      if (!on) exit 1
      while (n > 1 && lines[n - 1] ~ /^[ \t]*$/) n--
      sub(/[ \t]+$/, "", lines[n - 1])
      for (i = 0; i < n; i++) print lines[i]
    }'
}

check_text() {
  jq -r 'def pad(n): (. + "              ")[0:n];
    def word: if test("^[A-Za-z0-9_./:@=+,-]+$") then . else @sh end;
    def line(k; v): "  \(k | pad(10)) \(.status | pad(8)) \(v)\(if .reason then "\(if v == "" then "" else ": " end)\(.reason)" else "" end)";
    "tuteur: release check \(.tag) at \(.commit[0:7]) (\(.name)\(if .previous then ", after \(.previous)" else ", the first release" end))",
    (.rules.tag | line("tag"; if .status == "pass" then "free here and on \([.remotes[].name] | join(", "))" else "" end)),
    (.rules.branch | line("branch"; "\(.ref // .name)\(if .head then " (\(.head[0:7]))" else "" end)")),
    (.rules.changelog | line("changelog"; if .heading then "\(.heading) (\(.digest[0:19])…)" else "" end)),
    (.rules.version_file | line("version"; if .file then "\(.file)\(if .found then ": \(.found)" else "" end)" else "" end)),
    (.rules.descends | line("descends"; if .commit then "from \(.previous) (\(.commit[0:7]))" else "" end)),
    (.rules.docs | line("docs"; if .status == "pass" then "none names \(.previous)" else "" end)),
    if .result == "pass" then
      "tuteur: release check \(.tag): ready; next, in \(.repo):",
      (.next[] | "  \(.argv | map(word) | join(" "))  (\(.class))")
    elif .result == "fail" then "tuteur: release check \(.tag): not ready"
    else "tuteur: release check \(.tag): unknown (no rule fails; one could not be read)" end'
}

cmd_check() {
  local repo="" json="" branch="" version="" rev="" v remote="" r ref="" head="" commit tag prev="" t name url
  while [ $# -gt 0 ]; do
    case $1 in
      -C) { [ $# -ge 2 ] && [ -n "$2" ]; } || check_usage_error "-C needs a repository"; repo=$2; shift 2 ;;
      --branch) { [ $# -ge 2 ] && [ -n "$2" ]; } || check_usage_error "--branch needs a branch name"; branch=$2; shift 2 ;;
      --json) json=1; shift ;;
      --) shift ;;
      -h|--help) echo "$CHECK_USAGE: whether a commit is ready to be tagged as release VERSION; release-check/1 with --json"; exit 0 ;;
      -*) check_usage_error "unknown option $1" ;;
      *) if [ -z "$version" ]; then version=$1
         elif [ -z "$rev" ]; then rev=$1
         else check_usage_error "release check takes a version and a commit (also: $1)"; fi
         shift ;;
    esac
  done
  [ -n "$version" ] || check_usage_error "release check needs a version"
  is_semver "$version" || check_usage_error "$version is not a version (X.Y.Z or vX.Y.Z)"
  v=${version#v}
  if [ -n "$repo" ]; then cd "$repo" || die "can't cd to $repo"; fi
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not inside a git work tree: $(pwd)"
  TOP=$(git rev-parse --show-toplevel)
  cd "$TOP"

  # the publishing remote: origin, else the first; the default branch: its HEAD, else main
  if git remote | grep -qx origin; then remote=origin; else remote=$(git remote | head -1); fi
  if [ -z "$branch" ]; then
    branch=main
    if [ -n "$remote" ] && r=$(git symbolic-ref -q --short "refs/remotes/$remote/HEAD"); then branch=${r#"$remote/"}; fi
  fi
  for r in ${remote:+"refs/remotes/$remote/$branch"} "refs/heads/$branch"; do
    if head=$(git rev-parse -q --verify "$r^{commit}"); then ref=$r; break; fi
    head=""
  done
  if [ -n "$rev" ]; then
    commit=$(git rev-parse -q --verify "$rev^{commit}") || die "no commit $rev in $TOP"
  else
    [ -n "$ref" ] || die "no branch $branch here (${remote:+refs/remotes/$remote/$branch or }refs/heads/$branch): name a commit, or --branch"
    commit=$head
  fi

  # the previous release: the newest version tag here older than this one; the tag is named in its style
  while IFS= read -r t; do
    is_semver "$t" || continue
    if newer "$t" "$v" && { [ -z "$prev" ] || newer "$prev" "$t"; }; then prev=$t; fi
  done < <(git tag -l)
  if [ -n "$prev" ] && [[ $prev != v* ]]; then tag=$v; else tag=v$v; fi
  url=""; [ -z "$remote" ] || url=$(git remote get-url "$remote" 2>/dev/null) || url=""
  name=${url%/}; name=${name##*[/:]}; name=${name%.git}
  [ -n "$name" ] || name=$(basename "$TOP")

  # tag: free here and on every remote
  local here="" rs=() tr st x
  for t in "v$v" "$v"; do
    if git rev-parse -q --verify "refs/tags/$t" >/dev/null; then here=$t; break; fi
  done
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    rs+=("$(tag_remote_rule "$r" "$v")")
  done < <(git remote)
  local remotes='[]' reasons=()
  [ ${#rs[@]} -eq 0 ] || remotes=$(printf '%s\n' "${rs[@]}" | jq -s -c .)
  [ -z "$here" ] || reasons+=("$here is already a tag here, at $(git rev-parse --short=7 "refs/tags/$here^{commit}")")
  while IFS= read -r x; do reasons+=("$x"); done < <(jq -r '.[] | select(.status != "pass") | .reason' <<<"$remotes")
  # shellcheck disable=SC2046 # one word per status
  st=$(worst $(jq -r '.[].status' <<<"$remotes"))
  [ -z "$here" ] || st=fail
  if [ ${#rs[@]} -eq 0 ]; then st=fail; reasons+=("no remote: nowhere to push the tag"); fi
  local why=""
  if [ ${#reasons[@]} -gt 0 ]; then why=$(printf '%s; ' "${reasons[@]}"); why=${why%; }; fi
  if [ -n "$here" ] || jq -e 'any(.[]; .status == "fail")' <<<"$remotes" >/dev/null; then why="$why: tags never move"; fi
  tr=$(rule "$st" "$why" "$(jq -n -c --arg h "$here" --argjson r "$remotes" '{local: (if $h == "" then null else $h end), remotes: $r}')")

  # branch
  local br
  x=$(jq -n -c --arg n "$branch" --arg r "$ref" --arg h "$head" '{name: $n, ref: (if $r == "" then null else $r end), head: (if $h == "" then null else $h end)}')
  if [ -z "$ref" ]; then
    br=$(rule fail "no branch $branch here (${remote:+refs/remotes/$remote/$branch or }refs/heads/$branch)" "$x")
  elif git merge-base --is-ancestor "$commit" "$head" 2>/dev/null; then
    br=$(rule pass "" "$x")
  else
    br=$(rule fail "$ref (${head:0:7}) does not contain ${commit:0:7}: push it to $branch first" "$x")
  fi

  # changelog
  local cl section
  if ! git cat-file -e "$commit:CHANGELOG.md" 2>/dev/null; then
    cl=$(rule fail "there is no CHANGELOG.md at ${commit:0:7}" '{"file": "CHANGELOG.md", "heading": null, "digest": null}')
  # Not a pipe: changelog_section stops at the next heading, and with pipefail a long CHANGELOG.md would end git
  # show with SIGPIPE and fail the rule (tuteur's own, 163 KB, did, 2026-12-02).
  elif section=$(changelog_section "$v" < <(git show "$commit:CHANGELOG.md")); then
    cl=$(rule pass "" "$(jq -n -c --arg h "$(head -1 <<<"$section")" --arg d "sha256:$(printf '%s\n' "$section" | sha256sum | cut -d' ' -f1)" \
      '{file: "CHANGELOG.md", heading: $h, digest: $d}')")
  else
    cl=$(rule fail "CHANGELOG.md at ${commit:0:7} has no \`## $tag\` section (or \`## $v\`)" '{"file": "CHANGELOG.md", "heading": null, "digest": null}')
  fi

  # version_file
  local vf spec file="" pattern="" found
  if ! spec=$(git show "$commit:release.json" 2>/dev/null); then
    vf=$(rule skip "no release.json at ${commit:0:7}: the version is the tag's alone" '{"file": null, "found": null}')
  elif ! file=$(jq -er 'select(.release == 1 and (.version.file | type) == "string" and (.version.pattern | type) == "string") | .version.file' <<<"$spec" 2>/dev/null); then
    vf=$(rule fail 'release.json is not {"release": 1, "version": {"file", "pattern"}}' '{"file": null, "found": null}')
  else
    pattern=$(jq -r .version.pattern <<<"$spec")
    x=$(jq -n -c --arg f "$file" '{file: $f, found: null}')
    if ! git cat-file -e "$commit:$file" 2>/dev/null; then
      vf=$(rule fail "release.json names $file, which is not there" "$x")
    elif ! found=$(jq -nRr --arg p "$pattern" 'first(inputs | match($p) | .captures[0].string // empty)' < <(git show "$commit:$file") 2>/dev/null) || [ -z "$found" ]; then
      vf=$(rule fail "$file has no line matching release.json's pattern (with a group)" "$x")
    elif [ "$found" != "$v" ]; then
      vf=$(rule fail "$file says version $found, not $v" "$(jq -n -c --arg f "$file" --arg v "$found" '{file: $f, found: $v}')")
    else
      vf=$(rule pass "" "$(jq -n -c --arg f "$file" --arg v "$found" '{file: $f, found: $v}')")
    fi
  fi

  # descends and docs
  local de dc pc hits=() n
  if [ -z "$prev" ]; then
    de=$(rule skip "no earlier release: no version tag here older than $v" '{"previous": null, "commit": null}')
    dc=$(rule skip "no earlier release to still name" '{"previous": null, "hits": []}')
  else
    pc=$(git rev-parse "refs/tags/$prev^{commit}")
    x=$(jq -n -c --arg p "$prev" --arg c "$pc" '{previous: $p, commit: $c}')
    if git merge-base --is-ancestor "$pc" "$commit" 2>/dev/null; then de=$(rule pass "" "$x")
    else de=$(rule fail "${commit:0:7} does not descend from $prev (${pc:0:7})" "$x"); fi
    while IFS= read -r t; do
      [ -n "$t" ] || continue
      t=${t#"$commit":}
      hits+=("$(cut -d: -f1,2 <<<"$t")")
    done < <(git grep -n -I -E -e "$(ere "$name")[/@]$(ere "$prev")([^0-9.]|\\.[^0-9]|\\.?\$)" "$commit" -- '*.md' ':(exclude)CHANGELOG.md' || true)
    x=$(jq -n -c --arg p "$prev" --argjson h "$(json_array ${hits[@]+"${hits[@]}"})" '{previous: $p, hits: $h}')
    if [ ${#hits[@]} -eq 0 ]; then dc=$(rule pass "" "$x")
    else
      n=${#hits[@]}
      why="docs still name $prev: $(printf '%s, ' "${hits[@]:0:5}")"; why=${why%, }
      [ "$n" -le 5 ] || why="$why and $((n - 5)) more"
      dc=$(rule fail "$why" "$x")
    fi
  fi

  # the verdict, the message in the previous release's style, and the steps
  # shellcheck disable=SC2046 # one word per status
  st=$(worst $(jq -r '.status | if . == "skip" then "pass" else . end' <<<"$tr"$'\n'"$br"$'\n'"$cl"$'\n'"$vf"$'\n'"$de"$'\n'"$dc"))
  local message=$tag first=""
  if [ -n "$prev" ] && [ "$(git cat-file -t "refs/tags/$prev")" = tag ]; then
    first=$(git for-each-ref --format='%(contents:subject)' "refs/tags/$prev")
    if [[ $first == "$name $prev"* ]]; then message="$name $tag"
    elif [[ $first == "$name ${prev#v}"* ]]; then message="$name $v"; fi
  fi
  local verify=(tuteur release verify -C "$TOP" --json)
  [ "$branch" = main ] || verify+=(--branch "$branch")
  verify+=("$tag")
  local steps='[]'
  if [ "$st" = pass ]; then
    steps=$(jq -n -c --arg d "$TOP" --arg m "$message" --arg t "$tag" --arg c "$commit" --arg o "$remote" \
      --argjson verify "$(json_array "${verify[@]}")" \
      '[{class: "sign", cwd: $d, argv: ["git", "tag", "-s", "-m", $m, $t, $c]},
        {class: "read", cwd: $d, argv: ["git", "tag", "-v", $t]},
        {class: "push", cwd: $d, argv: ["git", "push", $o, "refs/tags/\($t)"]},
        {class: "read", cwd: $d, argv: $verify}]')
  fi
  local report
  report=$(jq -n -c --arg repo "$TOP" --arg name "$name" --arg v "$v" --arg tag "$tag" --arg c "$commit" --arg p "$prev" \
    --arg st "$st" --arg m "$message" --argjson tr "$tr" --argjson br "$br" --argjson cl "$cl" --argjson vf "$vf" \
    --argjson de "$de" --argjson dc "$dc" --argjson next "$steps" \
    '{version: 1, repo: $repo, name: $name, release: $v, tag: $tag, commit: $c, previous: (if $p == "" then null else $p end),
      result: $st, message: $m,
      rules: {tag: $tr, branch: $br, changelog: $cl, version_file: $vf, descends: $de, docs: $dc}, next: $next}')
  if [ -n "$json" ]; then jq . <<<"$report"; else check_text <<<"$report"; fi
  case $st in pass) exit 0 ;; fail) exit 1 ;; *) exit 3 ;; esac
}

sub=${1:-}; shift || true
case $sub in
  verify) cmd_verify "$@" ;;
  check) cmd_check "$@" ;;
  -h|--help|help) echo "$USAGE"; echo "$CHECK_USAGE" ;;
  *) echo "$USAGE" >&2; echo "$CHECK_USAGE" >&2; exit 2 ;;
esac
