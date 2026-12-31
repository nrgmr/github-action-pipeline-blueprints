#!/usr/bin/env bash
# Watch the revision that just took the traffic. Two checks, for MINUTES:
#   - the smoke test every 30 s; two failures in a row roll back
#   - the revision's 5xx share in Cloud Monitoring every minute (needs monitoring.viewer); MIN_ERRORS and
#     MAX_ERROR_PERCENT both reached roll back
# A rollback moves 100% of the traffic to PREVIOUS, writes rolled-back=true and fails the step.
set -euo pipefail

echo "rolled-back=false" >> "$GITHUB_OUTPUT"
url=$(gcloud run services describe "$SERVICE" --project="$PROJECT" --region="$REGION" --format='value(status.url)')
started=$(date -u +%FT%TZ)
end=$((SECONDS + MINUTES * 60))
smoke_failures=0 tick=0

roll_back() {
  echo "::error::$1"
  if [ -z "$PREVIOUS" ]; then
    echo "::error::No previous revision to roll back to; traffic stays on $REVISION."
    exit 1
  fi
  gcloud run services update-traffic "$SERVICE" --project="$PROJECT" --region="$REGION" \
    --to-revisions="$PREVIOUS=100" --quiet
  echo "rolled-back=true" >> "$GITHUB_OUTPUT"
  echo "Rolled back to $PREVIOUS: $1" >> "$GITHUB_STEP_SUMMARY"
  exit 1
}

# Prints "<5xx> <all>" for the revision since the traffic moved.
requests() {
  local now window
  now=$(date -u +%FT%TZ)
  window=$(( (MINUTES + 1) * 60 ))
  curl --fail --silent --show-error -G "https://monitoring.googleapis.com/v3/projects/$PROJECT/timeSeries" \
    -H "Authorization: Bearer $(gcloud auth print-access-token)" \
    --data-urlencode "filter=metric.type=\"run.googleapis.com/request_count\" AND resource.labels.service_name=\"$SERVICE\" AND resource.labels.revision_name=\"$REVISION\"" \
    --data-urlencode "interval.startTime=$started" --data-urlencode "interval.endTime=$now" \
    --data-urlencode "aggregation.alignmentPeriod=${window}s" \
    --data-urlencode "aggregation.perSeriesAligner=ALIGN_SUM" \
    --data-urlencode "aggregation.crossSeriesReducer=REDUCE_SUM" \
    --data-urlencode "aggregation.groupByFields=metric.labels.response_code_class" \
  | jq -r '[.timeSeries[]? | {class: .metric.labels.response_code_class,
             n: ([.points[].value.int64Value | tonumber] | add)}]
           | "\([.[] | select(.class == "5xx") | .n] | add // 0) \([.[].n] | add // 0)"'
}

while [ "$SECONDS" -lt "$end" ]; do
  if curl --fail --silent --show-error --max-time 20 -o /dev/null -H "Authorization: Bearer $TOKEN" "$url$SMOKE_PATH"; then
    smoke_failures=0
  else
    smoke_failures=$((smoke_failures + 1))
    [ "$smoke_failures" -lt 2 ] || roll_back "Smoke test failed twice in a row on $url$SMOKE_PATH"
  fi

  if [ $((tick % 2)) -eq 1 ]; then
    read -r errors total < <(requests)
    echo "$(date -u +%T) $REVISION: $errors 5xx of $total requests"
    if [ "$errors" -ge "$MIN_ERRORS" ] && [ $((errors * 100)) -ge $((total * MAX_ERROR_PERCENT)) ]; then
      roll_back "$errors 5xx of $total requests on $REVISION (limit $MAX_ERROR_PERCENT%, at least $MIN_ERRORS)"
    fi
  fi
  tick=$((tick + 1))
  sleep 30
done

echo "Verified $REVISION for $MINUTES minutes: smoke green, 5xx under the limit" >> "$GITHUB_STEP_SUMMARY"
