#!/usr/bin/env bash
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

sub=${1:-}; shift || true
case $sub in
  verify) cmd_verify "$@" ;;
  -h|--help|help) echo "$USAGE" ;;
  *) echo "$USAGE" >&2; exit 2 ;;
esac
