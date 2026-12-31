#!/usr/bin/env bash
set -euo pipefail

marker="<!-- release-preview -->"
if [ "$RESULT" = success ]; then
  state=success
  body=$(printf '%s\n**Preview in dev:** %s\n\nCommit %s, image %s. Removed when this pull request closes. Run: %s' \
    "$marker" "$URL" "$SHA" "$DIGEST" "$RUN_URL")
else
  state=failure
  body=$(printf '%s\n**Preview in dev failed** for %s (%s). Run: %s' "$marker" "$SHA" "$RESULT" "$RUN_URL")
fi

gh api --method POST "repos/$REPO/statuses/$SHA" -f state="$state" -f context=release/preview \
  -f description="Preview in dev: $RESULT" -f target_url="${URL:-$RUN_URL}" >/dev/null

comment=$(gh api "repos/$REPO/issues/$PR/comments" --paginate \
  --jq ".[] | select(.user.login == \"github-actions[bot]\" and (.body | contains(\"$marker\"))) | .id" | head -n 1)
if [ -n "$comment" ]; then
  gh api --method PATCH "repos/$REPO/issues/comments/$comment" -f body="$body" >/dev/null
else
  gh pr comment "$PR" --repo "$REPO" --body "$body" >/dev/null
fi
[ "$RESULT" = success ]
