#!/usr/bin/env bash
# Copyright 2025-2026 TuneOps Inc.
# All rights reserved.
#
# Workflow confirmation (local) — the judge (B-eec44, moved out of the workflow by C-16037).
#
# tuneops-ai/.github is public, so the org's required "Workflow review (org)" check (private tuneops-ci) never runs
# here. This repo keeps the same rule with this self-contained judge (bash + jq + gh, nothing private reused):
#
#   A PR that touches .github/workflows/**, .github/actions/** or this judge carries a '## Workflow confirmation'
#   block in its body whose
#     confirmed-by:  is a listed confirmer AND the PR's author, and
#     head:          is a prefix (>= 7 hex chars) of the PR's current head SHA.
#
# This file is itself protected: a PR that edits the judge needs a confirmation, and workflow-confirmation.yml runs
# the judge from the PR's base commit, so a PR is never judged by its own edit of it.
#
# Inputs (env): CONFIRMERS (comma-separated logins). Live: REPO and PR, read with `gh api` (GH_TOKEN). Fixture mode
# (scripts/test-workflow-confirmation.sh): PR_JSON_FILE (the GET /pulls/N object) and FILES_FILE (one path per line).
# Exit 0 confirmed or nothing to confirm; 1 not confirmed; 2 bad usage.
set -euo pipefail

PROTECTED='^(\.github/(workflows|actions)/|scripts/workflow-confirmation\.sh$)'

[ -n "${CONFIRMERS:-}" ] || { echo "::error::CONFIRMERS is empty" >&2; exit 2; }
if [ -n "${PR_JSON_FILE:-}" ]; then
  pr_json=$(cat "$PR_JSON_FILE")
  files=$(cat "${FILES_FILE:?FILES_FILE goes with PR_JSON_FILE}")
else
  [ -n "${REPO:-}" ] && [ -n "${PR:-}" ] || { echo "::error::REPO and PR are required" >&2; exit 2; }
  pr_json=$(gh api "repos/$REPO/pulls/$PR")
  files=$(gh api --paginate "repos/$REPO/pulls/$PR/files" --jq '.[].filename')
fi

author=$(jq -r '.user.login' <<<"$pr_json")
head_sha=$(jq -r '.head.sha' <<<"$pr_json")
body=$(jq -r '.body // ""' <<<"$pr_json" | tr -d '\r')

touched=$(grep -E "$PROTECTED" <<<"$files" || true)
if [ -z "$touched" ]; then
  echo "No workflow, action or judge file changed: nothing to confirm."
  exit 0
fi
echo "Workflow/action/judge files changed:"
printf '  %s\n' "${touched//$'\n'/$'\n'  }"

block=$(awk '/^## Workflow confirmation[[:space:]]*$/{f=1;next} /^## /{f=0} f' <<<"$body")
fail() {
  echo "::error title=Workflow confirmation (local)::$1"
  echo "Add to the PR body, as the PR's author ($author):"
  echo "## Workflow confirmation"
  echo "confirmed-by: $author"
  echo "head: ${head_sha:0:7}"
  exit 1
}
[ -n "$block" ] || fail "no '## Workflow confirmation' block in the PR body"

by=$(sed -n 's/^confirmed-by:[[:space:]]*\([^[:space:]]*\).*/\1/p' <<<"$block" | head -1)
head=$(sed -n 's/^head:[[:space:]]*\([0-9a-fA-F]*\).*/\1/p' <<<"$block" | head -1)

case ",$CONFIRMERS," in
  *",$by,"*) ;;
  *) fail "confirmed-by '$by' is not a listed confirmer ($CONFIRMERS)" ;;
esac
[ "$by" = "$author" ] || fail "confirmed-by '$by' is not the PR's author '$author'"
[ "${#head}" -ge 7 ] || fail "head '$head' is shorter than 7 hex characters"
case "$head_sha" in
  "$head"*) ;;
  *) fail "head '$head' is not the PR's current head ${head_sha:0:7} (a new push needs a fresh block)" ;;
esac
echo "Confirmed by $by at head ${head_sha:0:7}."
