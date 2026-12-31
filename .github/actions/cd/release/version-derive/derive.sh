#!/usr/bin/env bash
set -euo pipefail

prs_of() { gh api "repos/$REPO/commits/$1/pulls" --jq '.[].number'; }
semver() { grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1 || true; }

tags=$(gh api "repos/$REPO/tags" --paginate --jq '.[] | "\(.name) \(.commit.sha)"')

# A promote of a commit that already has a version (a redeploy, or a test of the
# pipeline) keeps that version: no new tag, the release record is updated instead.
existing=$(awk -v sha="$SHA" '$2 == sha { print $1 }' <<< "$tags" | semver)
if [ -n "$existing" ]; then
  { echo "version=$existing"; echo "previous="; echo "prs="; echo "existing=true"; } >> "$GITHUB_OUTPUT"
  exit 0
fi

previous=$(awk '{ print $1 }' <<< "$tags" | semver)
if [ -z "$previous" ]; then
  version=v1.0.0
  prs=$(prs_of "$SHA" | tr '\n' ' ')
else
  IFS=. read -r major minor patch <<< "${previous#v}"
  prs=$(gh api "repos/$REPO/compare/$previous...$SHA" --jq '.commits[].sha' \
    | while read -r commit; do prs_of "$commit"; done | sort -un | tr '\n' ' ')
  labels=$(for pr in $prs; do gh api "repos/$REPO/issues/$pr/labels" --jq '.[].name'; done | sort -u)
  # Every version this pipeline publishes is a prod deploy, so it is never 0.y.z
  # (semver.org: software used in production should already be 1.0.0). A repository
  # with 0.y.z tags from before this rule moves to v1.0.0 on its next release.
  if [ "$major" = 0 ]; then version=v1.0.0
  elif grep -qx semver:major <<< "$labels"; then version="v$((major + 1)).0.0"
  elif grep -qx semver:minor <<< "$labels"; then version="v$major.$((minor + 1)).0"
  else version="v$major.$minor.$((patch + 1))"
  fi
fi
{ echo "version=$version"; echo "previous=$previous"; echo "prs=$prs"; echo "existing=false"; } >> "$GITHUB_OUTPUT"
