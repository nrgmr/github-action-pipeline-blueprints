#!/usr/bin/env bash
set -euo pipefail

[[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "::error::Invalid digest '$DIGEST'"; exit 1; }
crane=$(command -v crane || { go install github.com/google/go-containerregistry/cmd/crane@v0.20.2 && echo "$(go env GOPATH)/bin/crane"; })
gcloud auth configure-docker "${SOURCE%%/*},${TARGET%%/*}" --quiet

"$crane" copy "$SOURCE@$DIGEST" "$TARGET:$TAG"
copied=$("$crane" digest "$TARGET:$TAG")
[ "$copied" = "$DIGEST" ] || { echo "::error::$TARGET:$TAG is $copied, expected $DIGEST"; exit 1; }
echo "digest=$copied" >> "$GITHUB_OUTPUT"
