#!/usr/bin/env bash
set -euo pipefail

text="Release of $REPO failed at: $FAILED. Prod is unchanged unless prod is listed. Run: $RUN_URL"
echo "text=$text" >> "$GITHUB_OUTPUT"

if [ "$EVENT" = push ]; then
  for pr in $(gh api "repos/$REPO/commits/$SHA/pulls" --jq '.[].number'); do
    gh pr comment "$pr" --repo "$REPO" --body "$text If main is still red at the end of the day, please revert." >/dev/null || true
  done
fi
