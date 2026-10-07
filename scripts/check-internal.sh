#!/usr/bin/env bash
# This repo is PUBLIC. Fail on anything shaped like MirrorStack internals.
# Copied from the public guide repo's check, with this repo's own file names excluded below
# and two extra patterns (more private repo names, citations into private source files).
# A reviewed false positive goes in .internal-allow (one fixed string per line).
set -euo pipefail
cd "$(dirname "$0")/.."

PATTERNS=(
  'api-platform|billing-engine|mirrorstack-core-v2|core-v2|mirrorstack-infra|mirrorstack-wiki|mirrorstack-docs-internal|mirrorstack-fleet|cdn-worker|dns-delegate-engine|api-client-shared|ms-app-modules|web-applications|web-account|web-ui-kit' # internal repos
  'ms_(account|agent|applications|billing|organizations|platform)|(app|mod|org)_<id>'  # database schemas
  'arn:aws:|amazonaws\.com|(^|[^0-9])[0-9]{12}([^0-9]|$)'                              # AWS ARNs, endpoints, account ids
  'dgx-spark|self-hosted'                                                               # CI runners
  'AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY|ghp_[A-Za-z0-9]{20,}|github_pat_|sk-ant-|xox[abp]-' # credentials
  'fleet\.sh|\.wt/|(^|[^A-Za-z0-9])T[0-9]{3,4}([^0-9]|$)|mirrorstack-ai/[a-z0-9-]+#[0-9]+'  # internal tooling, tasks, tickets
  '@origin/main:|origin/main:[A-Za-z0-9_./-]+:[0-9]+'                                  # evidence citations into private source files
)
SELF='^(scripts/check-internal\.sh|\.internal-allow|\.github/workflows/lint\.yml)$'

files=$(git ls-files 2>/dev/null | grep -vE "$SELF" || true)
[ -n "$files" ] || files=$(find . -type f -not -path './.git/*' | sed 's#^\./##' | grep -vE "$SELF" || true)

fail=0
for p in "${PATTERNS[@]}"; do
  hits=$(printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 grep -n -I -E "$p" 2>/dev/null || true)
  if [ -n "$hits" ] && [ -f .internal-allow ]; then
    hits=$(printf '%s\n' "$hits" | grep -v -F -f .internal-allow || true)
  fi
  if [ -n "$hits" ]; then
    printf '%s\n' "$hits" | sed 's/^/::error::internal detail in a PUBLIC repo: /'
    fail=1
  fi
done
exit $fail
