#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "usage: sudo $0 deploy <image> | rollback   (run on VM 109 in the Immich compose directory)" >&2
  exit 2
}

[ "$#" -ge 1 ] || usage
dir="${IMMICH_DIR:-/opt/immich}"
cd "$dir"
[ -f docker-compose.yml ] || [ -f compose.yml ] || { echo "no compose file in $dir; set IMMICH_DIR" >&2; exit 1; }
override=docker-compose.override.yml
stamp="$(date +%Y%m%d-%H%M%S)"

case "$1" in
  deploy)
    [ "$#" -eq 2 ] || usage
    image="$2"
    if ! docker image inspect "$image" >/dev/null 2>&1; then
      echo "pulling $image"
      docker pull "$image"
    fi
    if [ -e "$override" ]; then
      mv "$override" "$override.$stamp.bak"
      echo "moved existing $override aside to $override.$stamp.bak"
    fi
    mkdir -p backups
    echo "dumping the database to backups/immich-$stamp.sql.gz"
    docker exec immich_postgres pg_dumpall --clean --if-exists --username=postgres | gzip > "backups/immich-$stamp.sql.gz"
    cat > "$override" <<YAML
services:
  immich-server:
    image: $image
    environment:
      IMMICH_TRUSTED_PROXIES: 192.168.1.145
YAML
    docker compose up -d immich-server
    echo "waiting for the server"
    for _ in $(seq 1 60); do
      curl -sf http://127.0.0.1:2283/api/server/ping >/dev/null && break
      sleep 5
    done
    curl -sf http://127.0.0.1:2283/api/server/ping
    echo
    code="$(curl -s -o /dev/null -w '%{http_code}' -X POST http://127.0.0.1:2283/api/view-as/exit)"
    echo "view-as exit endpoint answers $code (200 means the fork is live)"
    [ "$code" = 200 ]
    ;;
  rollback)
    [ -e "$override" ] || { echo "no $override; already on the upstream image" >&2; exit 0; }
    mv "$override" "$override.$stamp.rolledback"
    docker compose up -d immich-server
    echo "rolled back to the image in the compose file; override kept as $override.$stamp.rolledback"
    ;;
  *) usage ;;
esac
