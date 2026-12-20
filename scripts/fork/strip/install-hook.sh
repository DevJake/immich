#!/usr/bin/env bash
set -euo pipefail
hooks="$(git rev-parse --path-format=absolute --git-common-dir)/hooks"
target="$hooks/pre-commit"
marker="immich-fork-mobile-comment-check"
mkdir -p "$hooks"
if [ -e "$target" ] && ! grep -q "$marker" "$target"; then
  aside="$target.$(date +%Y%m%d%H%M%S)"
  mv "$target" "$aside"
  echo "moved the existing pre-commit hook aside to $aside" >&2
fi
cat > "$target" <<HOOK
#!/bin/sh
: $marker
hook="\$(git rev-parse --show-toplevel)/.githooks/pre-commit"
[ -x "\$hook" ] || exit 0
exec "\$hook" "\$@"
HOOK
chmod 755 "$target"
echo "installed $target"
