#!/usr/bin/env bash
# Board problems are warnings: the deploy already happened, so the board never turns a run red.
set -uo pipefail

owner=${REPO%%/*}
name=${REPO#*/}
field=${BOARD_FIELD:-Status}
reader=${BOARD_TOKEN:-$GH_TOKEN}
prs=${PRS:-$(gh api "repos/$REPO/commits/$SHA/pulls" --jq '.[].number' | tr '\n' ' ')}

tickets_of() {
  GH_TOKEN=$reader gh api graphql -f owner="$owner" -f name="$name" -F pr="$1" -f query='
    query($owner: String!, $name: String!, $pr: Int!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $pr) { closingIssuesReferences(first: 20) { nodes { id number repository { nameWithOwner } } } }
      }
    }' --jq '.data.repository.pullRequest.closingIssuesReferences.nodes[] | "\(.id) \(.repository.nameWithOwner) \(.number)"'
}

board() {
  GH_TOKEN=$BOARD_TOKEN gh api graphql -f org="$owner" -F number="$BOARD_PROJECT" -f field="$field" -f query='
    query($org: String!, $number: Int!, $field: String!) {
      organization(login: $org) {
        projectV2(number: $number) { id field(name: $field) { ... on ProjectV2SingleSelectField { id options { id name } } } }
      }
    }' --jq '.data.organization.projectV2'
}

move() {
  local ticket=$1 ref=$2 project field_id option item
  project=$(board) || { echo "::warning::Cannot read project $BOARD_PROJECT"; return; }
  field_id=$(jq -r '.field.id // ""' <<< "$project")
  option=$(jq -r --arg s "$STATUS" '.field.options[]? | select(.name == $s) | .id' <<< "$project")
  [ -n "$field_id" ] && [ -n "$option" ] || { echo "::warning::No $field option '$STATUS' in project $BOARD_PROJECT"; return; }
  item=$(GH_TOKEN=$BOARD_TOKEN gh api graphql -f project="$(jq -r .id <<< "$project")" -f content="$ticket" -f query='
    mutation($project: ID!, $content: ID!) { addProjectV2ItemById(input: { projectId: $project, contentId: $content }) { item { id } } }' \
    --jq '.data.addProjectV2ItemById.item.id') || { echo "::warning::Cannot add $ref to the project"; return; }
  GH_TOKEN=$BOARD_TOKEN gh api graphql -f project="$(jq -r .id <<< "$project")" -f item="$item" -f field="$field_id" -f option="$option" -f query='
    mutation($project: ID!, $item: ID!, $field: ID!, $option: String!) {
      updateProjectV2ItemFieldValue(input: { projectId: $project, itemId: $item, fieldId: $field, value: { singleSelectOptionId: $option } }) { projectV2Item { id } }
    }' >/dev/null || { echo "::warning::Cannot set $field of $ref"; return; }
  echo "$ref: $STATUS" >> "$GITHUB_STEP_SUMMARY"
}

for pr in $prs; do
  found=0
  while read -r ticket ticket_repo number; do
    [ -n "${ticket:-}" ] || continue
    found=1
    if [ -n "${COMMENT:-}" ]; then
      GH_TOKEN=$reader gh issue comment "$number" --repo "$ticket_repo" --body "$COMMENT" >/dev/null || echo "::warning::Cannot comment on $ticket_repo#$number"
    fi
    if [ -n "${BOARD_TOKEN:-}" ] && [ -n "${BOARD_PROJECT:-}" ]; then move "$ticket" "$ticket_repo#$number"; fi
  done < <(tickets_of "$pr")
  [ "$found" = 1 ] || echo "::warning::Pull request #$pr closes no ticket visible to this token"
done
exit 0
