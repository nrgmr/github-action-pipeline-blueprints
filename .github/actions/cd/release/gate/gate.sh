#!/usr/bin/env bash
set -euo pipefail

prod_status() {
  gh api --method POST "repos/$REPO/statuses/$1" -f state="$2" -f context=release/prod \
    -f description="${3:0:140}" -f target_url="$RUN_URL" >/dev/null
}
refuse() {
  echo "::error::$2"
  [ -z "$1" ] || prod_status "$1" error "$2"
  echo "go=false" >> "$GITHUB_OUTPUT"
  exit 1
}

# Only the newest commit that passed staging may go to prod, so an older one never replaces a newer one.
latest="" digest=""
for sha in $(gh api "repos/$REPO/commits?sha=main&per_page=50" --jq '.[].sha'); do
  passed=$(gh api "repos/$REPO/commits/$sha/statuses" \
    --jq '[.[] | select(.context == "release/staging")][0] | select(.state == "success") | .description' || true)
  if [ -n "$passed" ]; then latest=$sha; digest=${passed##* }; break; fi
done

[ -n "$latest" ] || refuse "" "No commit on main has passed staging."
sha=${WANTED:-$latest}
[ "$sha" = "$latest" ] || refuse "$sha" "Only the newest commit that passed staging (${latest:0:12}) can be promoted."
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || refuse "$sha" "Cannot read the staged digest of ${sha:0:12}."

hold=$(gh issue list --repo "$REPO" --label prod-hold --state open --json number --jq '.[0].number // ""')
[ -z "$hold" ] || refuse "$sha" "Prod is on hold (#$hold). Close that issue to release it."

if [ -z "$APPROVER" ] && [ "$MODE" != auto ]; then
  prod_status "$sha" pending "Passed staging. Waiting for approval: run Release > promote."
  echo "go=false" >> "$GITHUB_OUTPUT"
  exit 0
fi

approver=${APPROVER:-auto}
prod_status "$sha" pending "Promoting to prod. Approved by $approver."
{ echo "go=true"; echo "sha=$sha"; echo "digest=$digest"; echo "approver=$approver"; } >> "$GITHUB_OUTPUT"
