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

# ── B-1bc4e (AC-B-1bc4e-2): structural guard on workflow-confirmation-base.yml ─────────────────────────────────────
# This section reads the workflow's source on purpose (a structural guard): the property is about what the file
# does not contain. The check runs on pull_request_target, so the workflow and the judge come from main, with a read
# token; it must never check out or run anything from the PR, or a PR could run its own code with that token and
# pass its own check. BASE_WF overrides the file (the planted variants below show each rule fails).
BASE_WF="${BASE_WF:-$HERE/../.github/workflows/workflow-confirmation-base.yml}"

# guard <file>: prints one line per rule broken; empty output = safe.
guard() {
  local f=$1
  [ -f "$f" ] || { echo "no $f"; return; }
  grep -q '^  pull_request_target:' "$f" || echo "not triggered on pull_request_target"
  grep -q '^  pull_request:' "$f" && echo "also triggered on pull_request (that run would use the PR's own copy)"
  grep -nE 'github\.event\.pull_request\.head\.(sha|ref)|github\.head_ref|refs/pull/' "$f" | sed 's/^/names a PR ref: line /'
  grep -nE '^[[:space:]]*ref:' "$f" | sed 's/^/checks out an explicit ref (default is the base branch): line /'
  grep -nE '^[[:space:]]*(contents|pull-requests|actions|checks|statuses|issues|id-token|packages):[[:space:]]*write' "$f" \
    | sed 's/^/grants write: line /'
  grep -q 'bash scripts/workflow-confirmation.sh' "$f" || echo "does not run the base judge scripts/workflow-confirmation.sh"
  return 0
}

structural() { # structural <name> <want: safe|unsafe> <file> [pattern]
  local name=$1 want=$2 f=$3 pat=${4:-} out
  out=$(guard "$f")
  if { [ "$want" = safe ] && [ -z "$out" ]; } || { [ "$want" = unsafe ] && [ -n "$out" ] && { [ -z "$pat" ] || grep -q -- "$pat" <<<"$out"; }; }; then
    good=$((good + 1)); echo "ok: $name"
  else
    bad=$((bad + 1)); echo "FAIL $name (want $want)"; printf '    %s\n' "$out"
  fi
}

structural "the base workflow runs only main's judge, never the PR's code" safe "$BASE_WF"
if [ -f "$BASE_WF" ]; then
  sed 's/^  pull_request_target:/  pull_request:/' "$BASE_WF" >"$WORK/wf1.yml"
  structural "planted: triggered on pull_request" unsafe "$WORK/wf1.yml" "also triggered on pull_request"
  awk '{print} /uses: actions\/checkout@/ {print "        with: {ref: ${{ github.event.pull_request.head.sha }}}"}' "$BASE_WF" >"$WORK/wf2.yml"
  structural "planted: a checkout of the PR head" unsafe "$WORK/wf2.yml" "names a PR ref"
  sed 's/pull-requests: read/pull-requests: write/' "$BASE_WF" >"$WORK/wf3.yml"
  structural "planted: a write grant" unsafe "$WORK/wf3.yml" "grants write"
  sed 's#bash scripts/workflow-confirmation.sh#bash head/scripts/workflow-confirmation.sh#' "$BASE_WF" >"$WORK/wf4.yml"
  structural "planted: running a PR-side copy of the judge" unsafe "$WORK/wf4.yml" "does not run the base judge"
fi

echo
echo "passed: $good  failed: $bad"
[ "$bad" -eq 0 ]
