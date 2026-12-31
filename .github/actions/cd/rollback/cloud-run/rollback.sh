#!/usr/bin/env bash
set -euo pipefail

marker() { sed -nE "s/.*<!-- $1: ([a-z0-9-]+) -->.*/\1/p" <<< "$body" | tail -n 1; }

tag=$(gh release list --repo "$REPO" --exclude-drafts --limit 1 --json tagName --jq '.[0].tagName // ""')
[ -n "$tag" ] || { echo "::error::No release to roll back"; exit 1; }
body=$(gh release view "$tag" --repo "$REPO" --json body --jq .body)
revision=$(marker revision)
previous=$(marker previous-revision)
sha=$(gh api "repos/$REPO/git/ref/tags/$tag" --jq .object.sha)
[ -n "$previous" ] || { echo "::error::$tag has no previous revision"; exit 1; }

serving=$(gcloud run services describe "$SERVICE" --project="$PROJECT" --region="$REGION" --format=json \
  | jq -r '[.status.traffic[] | select(.percent == 100)][0].revisionName // ""')
[ "$serving" = "$revision" ] || { echo "::error::Prod serves $serving, not $tag ($revision). Older changes are reverted on main."; exit 1; }

gcloud run services update-traffic "$SERVICE" --project="$PROJECT" --region="$REGION" --to-revisions="$previous=100" --quiet

gh label create prod-hold --repo "$REPO" --color B60205 --description "Promotion to prod is paused" --force >/dev/null
gh issue create --repo "$REPO" --label prod-hold --title "Prod hold: $tag rolled back" --body "$(printf '%s\n\n%s' \
  "@$ACTOR rolled back $tag. Prod serves $previous. Run: $RUN_URL" \
  "Promotion is paused while this issue is open. Fix or revert on main; when it passes staging, close this issue.")" >/dev/null
gh api --method POST "repos/$REPO/statuses/$sha" -f state=error -f context=release/prod \
  -f description="Rolled back by @$ACTOR. Prod on $previous, on hold." -f target_url="$RUN_URL" >/dev/null
echo "Rolled back $tag: prod serves $previous, on hold" >> "$GITHUB_STEP_SUMMARY"
