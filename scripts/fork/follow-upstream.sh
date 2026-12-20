#!/usr/bin/env bash
set -euo pipefail

repo="${IMMICH_FORK_REPO:-$HOME/Projects/immich-fork}"
host="${IMMICH_FRIEND_HOST:-immich-friend}"
registry="registry.home.arpa/immich/immich-server"
sensitive_paths=(
  server/src/middleware
  server/src/services/auth.service.ts
  server/src/services/session.service.ts
  server/src/services/shared-link.service.ts
  server/src/services/api-key.service.ts
  server/src/repositories/session.repository.ts
  server/src/repositories/websocket.repository.ts
  server/src/repositories/access.repository.ts
  server/src/controllers/auth.controller.ts
  server/src/controllers/session.controller.ts
  server/src/utils/access.ts
  server/src/app.module.ts
)

strip_subject="chore(fork): strip mobile comments"
flutter_bin="${IMMICH_FORK_FLUTTER_BIN:-/data/tools/flutter-3.47.9/bin}"

strip_and_commit() {
  local strip_script="${IMMICH_FORK_STRIP:-$PWD/scripts/fork/strip-mobile-comments}"
  [ -x "$strip_script" ] || return 0
  PATH="$flutter_bin:$PATH" "$strip_script" >/dev/null || return 1
  git add -u -- mobile
  git diff --cached --quiet -- mobile || git commit -q -m "$strip_subject"
}

port_commits() {
  local from="$1" source="$2" commit subject
  while read -r commit subject; do
    if [ "$subject" = "$strip_subject" ]; then
      strip_and_commit || return 1
      continue
    fi
    git cherry-pick -x "$commit" >/dev/null 2>&1 || return 1
  done < <(git log --reverse --topo-order --no-merges --format='%H %s' "$from..$source")
  strip_and_commit
}

main() {
notify() { notify-jake "$1" "Immich fork update" "${2:-default}" || true; }
trap 'notify "The weekly Immich fork update failed unexpectedly at line $LINENO; Loui'"'"'s server was not changed. Check: journalctl --user -u immich-fork-follow" high' ERR

cd "$repo"
git fetch -q upstream --tags
git fetch -q origin

deployed="v$(ssh "$host" 'sudo -n docker exec immich_server node -p "require(\"/usr/src/app/server/package.json\").version"')"
major="${deployed%%.*}"
latest="$(git tag -l "${major}.*" | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1)"

if [ "$latest" = "$deployed" ] || [ "$(printf '%s\n%s\n' "$latest" "$deployed" | sort -V | tail -1)" = "$deployed" ]; then
  echo "up to date: $deployed"
  exit 0
fi

source_branch="origin/release/${deployed}-viewas"
target_branch="release/${latest}-viewas"
git rev-parse -q --verify "$source_branch" >/dev/null || { notify "No fork branch $source_branch for the deployed $deployed; cannot port to $latest." high; exit 1; }
if git rev-parse -q --verify "origin/$target_branch" >/dev/null; then
  echo "$target_branch already exists on origin; a previous run is waiting for review or failed. Not redoing it."
  exit 0
fi

worktree="$repo/.worktrees/follow-$latest"
rm -rf "$worktree.failed"
wt -y switch -c "$target_branch" --base "$latest" >/dev/null 2>&1 || git worktree add -q -b "$target_branch" "$worktree" "$latest"
worktree="$(git worktree list --porcelain | awk -v b="refs/heads/$target_branch" '$1=="worktree"{p=$2} $1=="branch" && $2==b {print p}')"
cd "$worktree"

if ! port_commits "$deployed" "$source_branch"; then
  git cherry-pick --abort || true
  notify "View-as did not apply cleanly to Immich $latest (deployed: $deployed). Loui's server stays on $deployed. An agent needs to port it by hand (worktree $worktree)." high
  exit 1
fi

if ! { just install && gate heavy -- just check-server && gate heavy -- just check-web; } > "$worktree/follow-upstream-check.log" 2>&1; then
  notify "View-as on Immich $latest failed its checks (log: $worktree/follow-upstream-check.log). Loui's server stays on $deployed." high
  exit 1
fi

tag="${latest}-viewas.1"
docker build -q -f server/Dockerfile -t "$registry:$tag" \
  --build-arg BUILD_SOURCE_COMMIT="$(git rev-parse HEAD)" \
  --build-arg BUILD_SOURCE_REF="$target_branch" . >/dev/null
git push -q -u origin "$target_branch"

changed="$(git diff --name-only "$deployed" "$latest" -- "${sensitive_paths[@]}")"
if [ -n "$changed" ]; then
  printf '%s\n' "$changed" > "$worktree/follow-upstream-sensitive.txt"
  notify "Immich $latest with view-as is built and tested but NOT deployed: upstream changed auth code ($(printf '%s' "$changed" | wc -l) files, listed in $worktree/follow-upstream-sensitive.txt). Ask an agent to review and run: just ship-friend $tag" high
  exit 0
fi

if just ship-friend "$tag" > "$worktree/follow-upstream-ship.log" 2>&1; then
  notify "Loui's Immich updated to $latest with view-as ($tag)." default
else
  notify "Deploying $tag to Loui's server failed and was rolled back to $deployed (log: $worktree/follow-upstream-ship.log)." high
  exit 1
fi
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
