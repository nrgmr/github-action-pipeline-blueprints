#!/usr/bin/env bash
set -euo pipefail

if [ "$EXISTING" = true ]; then
  # Redeploy of a commit that already has this version: same tag, same release. Append a
  # record with the new revision; rollback reads the last markers, so it still goes back
  # to the revision before this version, not to the identical one just replaced.
  body=$(gh release view "$VERSION" --repo "$REPO" --json body --jq .body)
  marker() { sed -nE "s/.*<!-- $1: ([a-z0-9-]+) -->.*/\1/p" <<< "$body" | tail -n 1; }
  before=$(marker previous-revision)
  record=$(printf '%s\n\n**Redeploy record**\n\n- Image: %s\n- Approved by: %s\n- Revision: %s (replaced: %s)\n- Run: %s\n\n<!-- revision: %s -->\n<!-- previous-revision: %s -->' \
    "$body" "$DIGEST" "$APPROVER" "$REVISION" "${PREVIOUS_REVISION:-none}" "$RUN_URL" "$REVISION" "$before")
  gh release edit "$VERSION" --repo "$REPO" --notes "$record" >/dev/null
  gh api --method POST "repos/$REPO/statuses/$SHA" -f state=success -f context=release/prod \
    -f description="Prod serves $VERSION again (redeploy). Approved by $APPROVER." -f target_url="$RUN_URL" >/dev/null
  echo "Prod serves $VERSION again ($SHA, $REVISION): redeploy, no new version" >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi

gh api --method POST "repos/$REPO/git/refs" -f "ref=refs/tags/$VERSION" -f "sha=$SHA" >/dev/null

notes=(--generate-notes)
[ -z "$PREVIOUS" ] || notes+=(--notes-start-tag "$PREVIOUS")
record=$(printf '%s\n\n- Commit: %s\n- Image: %s\n- Approved by: %s\n- Revision: %s (previous: %s)\n- Run: %s\n\n<!-- revision: %s -->\n<!-- previous-revision: %s -->' \
  "**Deploy record**" "$SHA" "$DIGEST" "$APPROVER" "$REVISION" "${PREVIOUS_REVISION:-none}" "$RUN_URL" \
  "$REVISION" "$PREVIOUS_REVISION")
gh release create "$VERSION" --repo "$REPO" --verify-tag --title "$VERSION" "${notes[@]}" --notes "$record" >/dev/null

gh api --method POST "repos/$REPO/statuses/$SHA" -f state=success -f context=release/prod \
  -f description="Prod serves $VERSION. Approved by $APPROVER." -f target_url="$RUN_URL" >/dev/null
for pr in $PRS; do
  gh pr comment "$pr" --repo "$REPO" --body "Shipped to prod in $VERSION. $RUN_URL" >/dev/null || true
done
echo "Prod serves $VERSION ($SHA, $REVISION)" >> "$GITHUB_STEP_SUMMARY"
