#!/usr/bin/env bash
# Every relative Markdown link points at a file that exists.
# (Code blocks and inline code are skipped: Go generics such as ms.Provide[T](key) look like links.)
set -euo pipefail
cd "$(dirname "$0")/.."

fail=0
while IFS= read -r f; do
  dir=$(dirname "$f")
  while IFS= read -r link; do
    target=${link%%#*}
    case "$target" in ''|http://*|https://*|mailto:*) continue;; esac
    [ -e "$dir/$target" ] || { echo "::error file=$f::broken link: $link"; fail=1; }
  done < <(awk '/^[[:space:]]*(```|~~~)/{c=!c; next} !c' "$f" | sed -E 's/`[^`]*`//g' | grep -oE '\]\([^)[:space:]]+\)' | sed -E 's/^\]\(//; s/\)$//' || true)
done < <(find . -name '*.md' -not -path './.git/*' | sort)
exit $fail
