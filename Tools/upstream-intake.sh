#!/usr/bin/env bash
# Report upstream flo (kepelet/flo) commits that UPSTREAM.md has no decision for yet.
# Read-only: fetches the `upstream` remote, changes no branch, picks nothing.
#
#   Tools/upstream-intake.sh           # every pending commit, newest last
#   Tools/upstream-intake.sh --all     # also list commits the ledger already decided
#
# How to take a commit: see "Upstream intake" in CLAUDE.md.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
LEDGER=UPSTREAM.md
SHOW_ALL=0
[[ "${1:-}" == "--all" ]] && SHOW_ALL=1

git remote get-url upstream >/dev/null 2>&1 || { echo "no 'upstream' remote" >&2; exit 1; }
# Never push to kepelet/flo by accident.
if [[ "$(git remote get-url --push upstream)" != "DISABLED" ]]; then
  git remote set-url --push upstream DISABLED
  echo "(set upstream push URL to DISABLED)"
fi

git fetch upstream --prune --quiet

# Fork point: the last upstream commit main contains. We never merge upstream again,
# so this stays the 2026-09-29 develop commit; cherry-picks don't move it.
FORK=$(git merge-base main upstream/develop)
# Files our fork changed since the fork point (a pick touching these may conflict).
OURS=$(git diff --name-only "$FORK" main)

pending=0
for ref in $(git for-each-ref --format='%(refname:short)' refs/remotes/upstream | grep -v '/HEAD$'); do
  [[ "$ref" == "upstream" ]] && continue
  for sha in $(git rev-list --reverse --no-merges "$ref" ^main); do
    short=${sha:0:7}
    decided=0
    grep -q "\`$short" "$LEDGER" 2>/dev/null && decided=1
    if [[ $decided -eq 1 && $SHOW_ALL -eq 0 ]]; then continue; fi
    # Same commit seen from an earlier branch in this run.
    case " ${seen:-} " in *" $short "*) continue ;; esac
    seen="${seen:-} $short"

    subject=$(git log -1 --format=%s "$sha")
    date=$(git log -1 --format=%ad --date=short "$sha")
    type=$(sed -nE 's/^([a-z]+)(\([^)]*\))?!?:.*/\1/p' <<<"$subject")
    case "$type" in
      fix|perf|security|revert) hint="CANDIDATE" ;;
      feat|refactor|test)        hint="review" ;;
      ci|chore|docs|style|build) hint="likely skip" ;;
      *)                         hint="review" ;;
    esac
    files=$(git diff-tree --no-commit-id --name-only -r "$sha")
    overlap=$(comm -12 <(sort <<<"$files") <(sort <<<"$OURS") | tr '\n' ' ')
    nfiles=$(grep -c . <<<"$files" || true)

    [[ $decided -eq 1 ]] && hint="decided"
    [[ $decided -eq 0 ]] && pending=$((pending + 1))
    printf '%s  %s  %-22s [%s]  %s\n' "$short" "$date" "$ref" "$hint" "$subject"
    printf '         %s files' "$nfiles"
    if [[ -n "$overlap" ]]; then printf ', overlap with our changes: %s' "$overlap"; fi
    printf '\n'
  done
done

echo
echo "fork point $(git log -1 --format='%h %ad' --date=short "$FORK"); $pending commit(s) with no decision in $LEDGER"
