#!/usr/bin/env bash
set -euo pipefail
prefix="$1"
base_image="$(sed -n 's/^FROM \(ghcr.io\/immich-app\/base-server-dev:[^ ]*\) AS builder$/\1/p' server/Dockerfile)"
[ -n "$base_image" ] || { echo "no base-server-dev image in server/Dockerfile" >&2; exit 1; }
stamp="$prefix/.base-image"
if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$base_image" ]; then
  exit 0
fi
rm -rf "$prefix.tmp"
mkdir -p "$prefix.tmp"
docker run --rm "$base_image" bash -c 'cd /usr/local && tar cf - lib include' | tar xf - -C "$prefix.tmp"
sed -i "s#^prefix=.*#prefix=$prefix#" "$prefix.tmp"/lib/pkgconfig/*.pc
printf '%s\n' "$base_image" > "$prefix.tmp/.base-image"
rm -rf "$prefix"
mv "$prefix.tmp" "$prefix"
