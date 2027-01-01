#!/usr/bin/env bash
# Copyright 2025-2026 TuneOps Inc.
# All rights reserved.
#
# C-16037 (AC-C-16037-1): the Workflow confirmation (local) judge, on fixture PRs. No network: the judge reads the PR
# object and its file list from files (PR_JSON_FILE, FILES_FILE) instead of `gh api`.
# JUDGE overrides the script under test (a copy with one check removed shows which case catches it).
# Requires: bash, jq.   Usage: bash scripts/test-workflow-confirmation.sh
set -uo pipefail

command -v jq >/dev/null || { echo "Missing: jq"; exit 1; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JUDGE="${JUDGE:-$HERE/workflow-confirmation.sh}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
good=0
bad=0
HEAD_SHA=4ee0d80aaaabbbbccccddddeeeeffff000011112
WF=.github/workflows/ci.yml

# judge <name> <want exit> <grep pattern or ""> <author> <body> <files...>
judge() {
  local name=$1 want=$2 pat=$3 author=$4 body=$5
  shift 5
  jq -n --arg a "$author" --arg h "$HEAD_SHA" --arg b "$body" '{user: {login: $a}, head: {sha: $h}, body: $b}' >"$WORK/pr.json"
  printf '%s\n' "$@" >"$WORK/files"
  local out rc
  out=$(CONFIRMERS=zavale PR_JSON_FILE="$WORK/pr.json" FILES_FILE="$WORK/files" bash "$JUDGE" 2>&1)
  rc=$?
  if [ "$rc" -eq "$want" ] && { [ -z "$pat" ] || grep -q -- "$pat" <<<"$out"; }; then
    good=$((good + 1)); echo "ok: $name (exit $rc)"
  else
    bad=$((bad + 1)); echo "FAIL $name: exit $rc, want $want${pat:+ and \"$pat\"}"; printf '    %s\n' "$out"
  fi
}

block() { printf 'Summary\n\n## Workflow confirmation\nconfirmed-by: %s\nhead: %s\n\n## Test plan\n- x\n' "$1" "$2"; }

judge "no workflow path touched: nothing to confirm" 0 "nothing to confirm" zavale "no block" README.md renovate-config.json
judge "a workflow change with no block fails" 1 "no '## Workflow confirmation' block" zavale "just a body" "$WF"
judge "a confirmer not on the list fails" 1 "is not a listed confirmer" mallory "$(block mallory 4ee0d80)" "$WF"
judge "a listed confirmer who is not the author fails" 1 "is not the PR's author 'someone'" someone "$(block zavale 4ee0d80)" "$WF"
judge "a head shorter than 7 hex fails" 1 "shorter than 7 hex" zavale "$(block zavale 4ee0d8)" "$WF"
judge "a head that is not the current head fails" 1 "is not the PR's current head" zavale "$(block zavale 1234567)" "$WF"
judge "a valid block passes" 0 "Confirmed by zavale at head 4ee0d80" zavale "$(block zavale 4ee0d80aa)" "$WF" README.md
# the judge protects itself: editing it is a confirmed change, like a workflow
judge "an edit of the judge itself needs a block" 1 "no '## Workflow confirmation' block" zavale "no block" \
  scripts/workflow-confirmation.sh
judge "an action change needs one too" 1 "no '## Workflow confirmation' block" zavale "no block" \
  .github/actions/x/action.yml

echo
echo "passed: $good  failed: $bad"
[ "$bad" -eq 0 ]
