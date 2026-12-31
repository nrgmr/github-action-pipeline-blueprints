#!/usr/bin/env bash
set -euo pipefail

# A ticket in another private repository is invisible to the workflow token, so the keyword also counts.
keyword='(^|[^a-z])(close[sd]?|fix(e[sd])?|resolve[sd]?)[[:space:]]+([a-z0-9_.-]+/[a-z0-9_.-]+)?#[0-9]+'
grep -qiE "$keyword" <<< "$BODY" && exit 0

query='query($owner: String!, $name: String!, $pr: Int!) {
  repository(owner: $owner, name: $name) { pullRequest(number: $pr) { closingIssuesReferences(first: 1) { totalCount } } }
}'
for attempt in 1 2 3 4 5 6; do
  count=$(gh api graphql -f owner="${REPO%%/*}" -f name="${REPO#*/}" -F pr="$PR" -f query="$query" \
    --jq '.data.repository.pullRequest.closingIssuesReferences.totalCount')
  [ "$count" -eq 0 ] || exit 0
  [ "$attempt" -eq 6 ] || sleep 10
done
echo "::error::Link the ticket this pull request delivers: 'Closes #123' or 'Closes nrgmr/<repo>#123' in the description."
exit 1
