#!/usr/bin/env bash
set -euo pipefail

for user in $USERS; do
  if [ "${user,,}" = "${ACTOR,,}" ]; then
    echo "team=user list" >> "$GITHUB_OUTPUT"
    exit 0
  fi
done

[ -n "$TEAMS" ] || { echo "::error::Only $USERS can do this. @$ACTOR is not."; exit 1; }
[ -n "$GH_TOKEN" ] || { echo "::error::org-read-token is not set"; exit 1; }
for team in $TEAMS; do
  state=$(gh api "orgs/$ORG/teams/$team/memberships/$ACTOR" --jq .state 2>/dev/null || true)
  if [ "$state" = active ]; then
    echo "team=$team" >> "$GITHUB_OUTPUT"
    exit 0
  fi
done
echo "::error::Only ${USERS:+$USERS or }members of $TEAMS can do this. @$ACTOR is not."
exit 1
