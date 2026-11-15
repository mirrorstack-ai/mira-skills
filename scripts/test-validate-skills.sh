#!/usr/bin/env bash
# Negative tests for scripts/validate-skills.sh: the hand-off rule (a deploy-like command is never an agent action)
# must FAIL on crafted bad skills and pass on the real tree. Each case copies the repository to a temp dir, injects
# one change and runs the validator there. Nothing here runs a CLI command: the injected text is only markdown.
#
# Usage: scripts/test-validate-skills.sh
set -uo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail=0

D="module dep""loy"   # built in two parts so this file never reads as a command line itself
M="module mo""ve"
R="module redep""loy"
W="apps web dep""loy"

fresh() { rm -rf "$work/r"; mkdir "$work/r"; tar -C "$root" --exclude=.git -cf - . | tar -C "$work/r" -xf -; }
skill() { echo "$work/r/skills/mirrorstack-module/SKILL.md"; }
ref() { echo "$work/r/skills/mirrorstack-module/references/errors.md"; }

expect() { # expect pass|fail <name>
  local want="$1" name="$2" out rc=0
  out="$(bash "$work/r/scripts/validate-skills.sh" 2>&1)" || rc=$?
  if [ "$want" = fail ] && [ "$rc" -ne 0 ] && printf '%s' "$out" | /usr/bin/grep -q "hand-off command\|hand-off"; then echo "ok   $name (rejected)"
  elif [ "$want" = pass ] && [ "$rc" -eq 0 ]; then echo "ok   $name (accepted)"
  else echo "FAIL $name (wanted $want, exit $rc)"; printf '%s\n' "$out" | tail -5; fail=1; fi
}

fresh; expect pass "the real tree"

fresh; printf '\n8. Then run `mirrorstack %s` to ship it.\n' "$D" >> "$(skill)"; expect fail "agent step: run the release command (SKILL.md)"
fresh; printf '\n8. Then run `mirrorstack %s`.\n' "$M" >> "$(skill)"; expect fail "agent step: run the move command (SKILL.md)"
fresh; printf '\nShip it with `%s`.\n' "$W" >> "$(skill)"; expect fail "bare website deploy (SKILL.md)"
fresh; printf '\nNever run it yourself, hand it over. Next run `%s` now.\n' "$R" >> "$(skill)"; expect fail "hand-off words, then an agent run on the same line"
fresh; printf '\nStep 3: run `mirrorstack %s`.\n' "$D" >> "$(ref)"; expect fail "agent step in a reference file"
fresh; printf '\n```sh\nmirrorstack %s\n```\n' "$D" >> "$(skill)"; expect fail "unmarked code block"
fresh; printf '\n| Ship it | `%s` |\n' "$D" >> "$(skill)"; expect fail "table row without the (user runs) marker"
fresh; printf '\n| Ship it | `%s` the user runs |\n' "$D" >> "$(skill)"; expect fail "table row with loose words but not the (user runs) marker"
fresh; printf '\n| Ship it | `%s` (user runs) |\n' "$D" >> "$(skill)"; expect pass "table row with the (user runs) marker"
fresh; printf '\n<!-- never-run -->\n```sh\nmirrorstack %s\n```\n' "$D" >> "$(skill)"; expect pass "a marked do-not-run block"
fresh; printf '\nThe user runs `%s` in their own terminal; never run it yourself.\n' "$D" >> "$(skill)"; expect pass "a hand-off line"

if [ "$fail" -eq 0 ]; then echo "test-validate-skills: all cases passed"; else echo "test-validate-skills: FAILED"; exit 1; fi
