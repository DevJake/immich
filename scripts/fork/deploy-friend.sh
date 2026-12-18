#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "usage: sudo $0 deploy <image> <ml-version> | rollback   (run on the friend server)" >&2
  exit 2
}

[ "$#" -ge 1 ] || usage
cd /srv/immich
override=docker-compose.override.yml
stamp="$(date +%Y%m%d-%H%M%S)"

wait_for_server() {
  for _ in $(seq 1 60); do
    [ "$(curl -s -m 5 http://127.0.0.1:2283/api/server/ping)" = '{"res":"pong"}' ] && return 0
    sleep 5
  done
  return 1
}

case "$1" in
  deploy)
    [ "$#" -eq 3 ] || usage
    image="$2"
    ml_version="$3"
    docker image inspect "$image" >/dev/null
    echo "taking a backup through immich-backup.service"
    systemctl start immich-backup.service
    cp -p .env ".env.$stamp.bak"
    if [ -e "$override" ]; then
      cp -p "$override" "$override.$stamp.bak"
    fi
    sed -i "s/^IMMICH_VERSION=.*/IMMICH_VERSION=$ml_version/" .env
    cat > "$override" <<YAML
services:
  immich-server:
    image: $image
    environment:
      IMMICH_TRUSTED_PROXIES: 172.18.0.1
YAML
    docker compose pull --quiet immich-machine-learning
    docker compose up -d immich-server immich-machine-learning
    if ! wait_for_server; then
      echo "server did not answer; restoring the previous override and .env" >&2
      cp -p ".env.$stamp.bak" .env
      if [ -e "$override.$stamp.bak" ]; then cp -p "$override.$stamp.bak" "$override"; else rm -f "$override"; fi
      docker compose up -d immich-server immich-machine-learning
      exit 1
    fi
    code="$(curl -s -o /dev/null -w '%{http_code}' -X POST http://127.0.0.1:2283/api/view-as/exit)"
    echo "view-as exit endpoint answers $code"
    [ "$code" = 200 ]
    ;;
  rollback)
    latest_env="$(ls -t .env.*.bak 2>/dev/null | head -1 || true)"
    current_major="$(sed -n 's/^IMMICH_VERSION=v\([0-9]*\).*/\1/p' .env)"
    if [ -n "$latest_env" ] && [ "$(sed -n 's/^IMMICH_VERSION=v\([0-9]*\).*/\1/p' "$latest_env")" != "$current_major" ]; then
      echo "refusing: $latest_env is for another major version; a cross-major rollback needs upgrade-friend-v4.sh rollback, which restores the matching database" >&2
      exit 1
    fi
    [ -e "$override" ] && mv "$override" "$override.$stamp.rolledback"
    if [ -n "$latest_env" ]; then cp -p "$latest_env" .env; fi
    docker compose up -d immich-server immich-machine-learning
    wait_for_server
    echo "rolled back to upstream $(grep ^IMMICH_VERSION= .env)"
    ;;
  *) usage ;;
esac
