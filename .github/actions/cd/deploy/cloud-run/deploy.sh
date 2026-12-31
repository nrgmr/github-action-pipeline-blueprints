#!/usr/bin/env bash
set -euo pipefail

[[ "$SHA" =~ ^[0-9a-f]{40}$ ]] || { echo "::error::Invalid commit $SHA"; exit 1; }
tag="${TAG:-c-${SHA:0:12}}"
[[ "$tag" =~ ^[a-z][a-z0-9-]{0,45}$ ]] || { echo "::error::Invalid tag $tag"; exit 1; }
describe() { gcloud run services describe "$SERVICE" --project="$PROJECT" --region="$REGION" --format=json; }

previous=$(describe | jq -r '[.status.traffic[] | select(.percent == 100)][0].revisionName // ""')
gcloud run deploy "$SERVICE" --project="$PROJECT" --region="$REGION" \
  --image="$IMAGE" --no-traffic --tag="$tag" --update-labels="commit-sha=$SHA" --quiet

described=$(describe)
{
  echo "tag=$tag"
  echo "revision=$(jq -r --arg t "$tag" '.status.traffic[] | select(.tag == $t) | .revisionName' <<< "$described")"
  echo "url=$(jq -r --arg t "$tag" '.status.traffic[] | select(.tag == $t) | .url' <<< "$described")"
  echo "service_url=$(jq -r '.status.url' <<< "$described")"
  echo "previous_revision=$previous"
} >> "$GITHUB_OUTPUT"
