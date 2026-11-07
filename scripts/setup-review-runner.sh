#!/bin/bash
# Adds a second self-hosted runner on this Mac, labelled mango-reader-review, for the Claude review/merge jobs
# so they don't queue behind Xcode CI. Reuses the binaries of the existing CI runner. Run once.
set -euo pipefail

SRC=~/actions-runner-manga-reader
DEST=~/actions-runner-manga-reader-review
REPO=fattystack/mango-reader

mkdir -p "$DEST"
rsync -a --exclude _work --exclude _diag --exclude .runner --exclude '.credentials*' --exclude .service "$SRC/" "$DEST/"
cd "$DEST"
token=$(gh api -X POST "repos/$REPO/actions/runners/registration-token" --jq .token)
./config.sh --unattended --replace --url "https://github.com/$REPO" --token "$token" \
  --name "$(scutil --get LocalHostName)-manga-reader-review" --labels mango-reader-review --work _work
./svc.sh install
./svc.sh start

# The linters the review runs on changed files when they're installed. Optional.
brew install shellcheck actionlint swiftlint gitleaks || echo "Linters not installed; reviews run without them."
