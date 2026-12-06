#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

server_files=()
web_files=()
medium_files=()
for p in "$@"; do
  case "$p" in
    server/test/medium/*) medium_files+=("${p#server/}") ;;
    server/*) server_files+=("${p#server/}") ;;
    web/*) web_files+=("${p#web/}") ;;
    *) echo "fast: ignoring path outside server/ and web/: $p" >&2 ;;
  esac
done

run_server=0
run_web=0
if [ "$#" -eq 0 ]; then
  run_server=1
  run_web=1
fi
[ "${#server_files[@]}" -gt 0 ] || [ "${#medium_files[@]}" -gt 0 ] && run_server=1
[ "${#web_files[@]}" -gt 0 ] && run_web=1

existing() { for f in "$@"; do [ -e "$f" ] && printf '%s\n' "$f"; done; }

if [ "$run_server" -eq 1 ]; then
  (
    cd server
    if [ "${#server_files[@]}" -gt 0 ]; then
      mapfile -t present < <(existing "${server_files[@]}")
      if [ "${#present[@]}" -gt 0 ]; then
        pnpm exec prettier --check "${present[@]}"
        mapfile -t ts < <(printf '%s\n' "${present[@]}" | grep -E '\.ts$' || true)
        if [ "${#ts[@]}" -gt 0 ]; then pnpm exec eslint --max-warnings 0 "${ts[@]}"; fi
      fi
    else
      pnpm exec prettier --cache --check .
      pnpm exec eslint "src/**/*.ts" "test/**/*.ts" --max-warnings 0
    fi
    pnpm exec tsc --noEmit
    if [ "${#server_files[@]}" -gt 0 ]; then
      mapfile -t present < <(existing "${server_files[@]}")
      if [ "${#present[@]}" -gt 0 ]; then pnpm exec vitest --config test/vitest.config.mjs related --run --passWithNoTests "${present[@]}"; fi
    elif [ "${#medium_files[@]}" -eq 0 ]; then
      pnpm exec vitest --config test/vitest.config.mjs run
    fi
    if [ "${#medium_files[@]}" -gt 0 ]; then
      pnpm exec vitest --config test/vitest.config.medium.mjs run "${medium_files[@]}"
    fi
  )
fi

if [ "$run_web" -eq 1 ]; then
  (
    cd web
    if [ "${#web_files[@]}" -gt 0 ]; then
      mapfile -t present < <(existing "${web_files[@]}")
      if [ "${#present[@]}" -gt 0 ]; then
        pnpm exec prettier --check "${present[@]}"
        pnpm exec eslint --max-warnings 0 "${present[@]}"
      fi
    else
      pnpm exec prettier --cache --check .
      pnpm exec eslint . --max-warnings 0 --concurrency 4
    fi
    pnpm run check:svelte
    pnpm exec tsc --noEmit
    if [ "${#web_files[@]}" -gt 0 ]; then
      mapfile -t present < <(existing "${web_files[@]}")
      if [ "${#present[@]}" -gt 0 ]; then pnpm exec vitest related --run --passWithNoTests "${present[@]}"; fi
    else
      pnpm exec vitest run
    fi
  )
fi
