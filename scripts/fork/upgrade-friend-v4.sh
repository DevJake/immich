#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "usage: sudo $0 preflight <server-image> | upgrade <server-image> | verify | rollback <previous-server-image> <previous-ml-version>" >&2
  exit 2
}

immich_dir="${IMMICH_DIR:-/srv/immich}"
library_root="${LIBRARY_ROOT:-/srv/immich-library}"
pg_data="${PG_DATA:-$library_root/postgres}"
dump_dir="${DUMP_DIR:-$library_root/db-dump}"
pg_container="${PG_CONTAINER:-immich_postgres}"
server_container="${SERVER_CONTAINER:-immich_server}"
api="${IMMICH_API:-http://127.0.0.1:2283/api}"
manage_units="${MANAGE_UNITS:-1}"
vault_script_src="${VAULT_SCRIPT_SRC:-/tmp/immich-vault.v4}"
pg19_upgrade_image="ghcr.io/immich-app/postgres:19-vectorchord1.5.0-upgrade@sha256:7b4d976b9e08176b2f7263e3b22f1d0cb9407d71686bf1c58a79a1728156e26d"
ml_version="v4.0.0"
stamp="$(date +%Y%m%d-%H%M%S)"
state_dir="$immich_dir/upgrade-v4"
compose=(docker compose --project-directory "$immich_dir")

log() { printf '%s %s\n' "$(date -Is)" "$*"; }
die() { log "FAILED: $*" >&2; exit 1; }

server_answers() {
  for _ in $(seq 1 90); do
    [ "$(curl -s -m 5 "$api/server/ping")" = '{"res":"pong"}' ] && return 0
    sleep 5
  done
  return 1
}

pg_ready() {
  for _ in $(seq 1 120); do
    docker exec "$pg_container" pg_isready -U postgres -q 2>/dev/null && return 0
    sleep 2
  done
  return 1
}

pg_ready_after_init() {
  local logs
  for _ in $(seq 1 120); do
    logs=$(docker logs "$pg_container" 2>&1)
    if [[ $logs == *'PostgreSQL init process complete; ready for start up.'* ]] &&
      docker exec "$pg_container" pg_isready -U postgres -q 2>/dev/null; then
      return 0
    fi
    sleep 2
  done
  return 1
}

psql_immich() { docker exec -i "$pg_container" psql -U postgres -d immich -tAX -v ON_ERROR_STOP=1 "$@"; }

invalid_databases() { docker exec -i "$pg_container" psql -U postgres -d postgres -tAX -c "select string_agg(datname, ',') from pg_database where datconnlimit = -2"; }

asset_count() { psql_immich -c 'select count(*) from asset'; }

check_dump() {
  local dump=$1 tail_text
  tail_text=$(tail -c 2000 "$dump")
  [[ $tail_text == *'PostgreSQL database cluster dump complete'* ]] || die "$dump does not end with the cluster-complete marker"
  grep -q '^-- Database "template1" dump$' "$dump" || die "$dump has no template1 section"
  grep -q '^CREATE TABLE public.asset (' "$dump" || die "$dump has no asset table"
  grep -q '^COPY public.asset (' "$dump" || die "$dump has no asset rows"
}

preflight() {
  local image=$1
  docker image inspect "$image" >/dev/null || die "image $image is not loaded"
  [ "$(psql_immich -c 'show server_version_num' | cut -c1-2)" = 14 ] || die "database is not PostgreSQL 14; nothing to upgrade"
  [ -z "$(invalid_databases)" ] || die "the cluster has invalid databases ($(invalid_databases)); pg_upgrade would refuse it"
  local pg_bytes free_bytes
  pg_bytes=$(du -sb "$pg_data" | cut -f1)
  free_bytes=$(df -B1 --output=avail "$library_root" | tail -1)
  (( free_bytes > pg_bytes * 3 + ${FREE_MARGIN_GIB:-5} * 1024 * 1024 * 1024 )) || die "not enough free space on $library_root for the dump, the new cluster and the old one"
  [ -s "$vault_script_src" ] || die "the v4 vault script is missing at $vault_script_src"
  bash -n "$vault_script_src" || die "the v4 vault script does not parse"
  grep -q '^      - ${UPLOAD_LOCATION}:/data$' "$immich_dir/docker-compose.yml" || die "compose layout changed: upload mount line not found"
  grep -q "image: ghcr.io/immich-app/postgres:14-" "$immich_dir/docker-compose.yml" || die "compose layout changed: database image line not found"
  docker pull -q "$pg19_upgrade_image" >/dev/null
  if grep -q '^  immich-machine-learning:' "$immich_dir/docker-compose.yml"; then
    docker pull -q "ghcr.io/immich-app/immich-machine-learning:$ml_version" >/dev/null
  fi
  log "preflight ok: images present, $(( free_bytes / 1024 / 1024 / 1024 )) GiB free, database $(( pg_bytes / 1024 / 1024 )) MiB"
}

upgrade() {
  local image=$1
  preflight "$image"
  install -d -m 700 "$state_dir"
  cp -p "$immich_dir/docker-compose.yml" "$state_dir/docker-compose.yml.$stamp"
  cp -p "$immich_dir/.env" "$state_dir/env.$stamp"
  [ ! -e "$immich_dir/docker-compose.override.yml" ] || cp -p "$immich_dir/docker-compose.override.yml" "$state_dir/override.$stamp"
  printf '%s\n' "$stamp" > "$state_dir/last-upgrade"

  log "fresh pre-upgrade dump"
  docker exec "$pg_container" pg_dumpall --clean --if-exists --username=postgres > "$dump_dir/immich-pre-v4-$stamp.sql.tmp"
  mv "$dump_dir/immich-pre-v4-$stamp.sql.tmp" "$dump_dir/immich-pre-v4-$stamp.sql"
  check_dump "$dump_dir/immich-pre-v4-$stamp.sql"
  asset_count > "$state_dir/assets.$stamp"
  log "pre-upgrade dump verified; $(cat "$state_dir/assets.$stamp") assets"
  if [ "$manage_units" = 1 ]; then
    log "backup snapshot to the homelab"
    systemctl start immich-backup.service
  fi

  if [ "$manage_units" = 1 ] && systemctl is-active -q immich-alert.timer; then
    systemctl stop immich-alert.timer
    trap 'systemctl start immich-alert.timer' EXIT
    log "alerts paused for the cutover; they resume when this script exits"
  fi

  log "installing the v4-aware vault script"
  if [ "$manage_units" = 1 ]; then
    cp -p /usr/local/sbin/immich-vault "/usr/local/sbin/immich-vault.bak-$stamp"
    install -m 755 "$vault_script_src" /usr/local/sbin/immich-vault
    systemctl restart immich-vault-watch.service
  fi

  log "stopping Immich"
  "${compose[@]}" down

  log "editing compose: PostgreSQL 19 upgrade image and the /cache mount"
  sed -i "s#^    image: ghcr.io/immich-app/postgres:14-.*#    image: $pg19_upgrade_image#" "$immich_dir/docker-compose.yml"
  sed -i 's#^      - ${UPLOAD_LOCATION}:/data$#      - ${UPLOAD_LOCATION}:/data\n      - ./cache:/cache#' "$immich_dir/docker-compose.yml"
  install -d "$immich_dir/cache"
  sed -i "s/^IMMICH_VERSION=.*/IMMICH_VERSION=$ml_version/" "$immich_dir/.env"
  if [ -e "$immich_dir/docker-compose.override.yml" ]; then
    sed -i "s#^    image: .*immich-server.*#    image: $image#" "$immich_dir/docker-compose.override.yml"
  fi

  log "starting PostgreSQL 19; it upgrades the 14 cluster in place"
  "${compose[@]}" up -d database
  pg_ready || { docker logs "$pg_container" 2>&1 | tail -40; die "PostgreSQL 19 did not come up; run rollback"; }
  local pg_log
  pg_log=$(docker logs "$pg_container" 2>&1)
  [[ $pg_log == *'Major upgrade 14 -> 19 complete'* ]] || die "no upgrade completion line in the database log; run rollback"
  [ "$(psql_immich -c 'show server_version_num' | cut -c1-2)" = 19 ] || die "database is not PostgreSQL 19 after the upgrade"

  log "keeping passkey login off, as it was on v3"
  psql_immich -c "update system_metadata set value = value || jsonb_build_object('passkey', coalesce(value->'passkey', '{}'::jsonb) || '{\"enabled\": false}'::jsonb) where key = 'system-config'"

  log "starting Immich v4"
  "${compose[@]}" up -d
  server_answers || { docker logs "$server_container" 2>&1 | tail -60; die "Immich v4 did not answer; run rollback"; }
  verify
}

verify() {
  local version code
  version=$(curl -s "$api/server/version")
  [[ $version == *'"major":4'* ]] || die "server reports $version"
  code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$api/view-as/exit")
  [ "$code" = 200 ] || die "view-as exit answers $code"
  local drift=""
  for _ in $(seq 1 60); do
    drift=$(docker exec "$server_container" immich-admin schema-check 2>&1) || true
    [[ $drift == *'No schema drift detected'* ]] && break
    sleep 5
  done
  [[ $drift == *'No schema drift detected'* ]] || die "schema drift that did not settle within 5 minutes: $drift"
  [ "$(psql_immich -c "select count(*) from pg_indexes where indexname in ('clip_index', 'face_index')")" = 2 ] || die "vector indexes missing"
  [ "$(psql_immich -c "select value->'passkey'->>'enabled' from system_metadata where key = 'system-config'")" = false ] || die "passkey login is not pinned off"
  [ "$(psql_immich -c "select value->'trash'->>'days' from system_metadata where key = 'system-config'")" = 90 ] || die "bin retention is not 90 days"
  if [ "$manage_units" = 1 ]; then
    systemctl is-active -q immich-vault-watch.service || die "vault watcher is not running"
    systemctl start immich-backup.service
    systemctl start immich-alert.service
  fi
  log "verified: $version, view-as answers, no schema drift, vector indexes present, passkeys off, bin 90 days"
}

rollback() {
  local previous_image=$1 previous_ml=$2 last dump
  last=$(cat "$state_dir/last-upgrade") || die "no recorded upgrade to roll back"
  dump="$dump_dir/immich-pre-v4-$last.sql"
  [ -s "$dump" ] || die "pre-upgrade dump $dump is missing"
  check_dump "$dump"
  [ -s "$state_dir/assets.$last" ] || die "no recorded asset count for $last"
  log "stopping Immich"
  "${compose[@]}" down
  log "moving the v4 database aside, keeping it"
  mv -T "$pg_data" "$pg_data.v4-rolled-back-$stamp"
  install -d -m 700 "$pg_data"
  log "restoring compose, .env and override from $last"
  cp -p "$state_dir/docker-compose.yml.$last" "$immich_dir/docker-compose.yml"
  cp -p "$state_dir/env.$last" "$immich_dir/.env"
  [ ! -e "$state_dir/override.$last" ] || cp -p "$state_dir/override.$last" "$immich_dir/docker-compose.override.yml"
  sed -i "s/^IMMICH_VERSION=.*/IMMICH_VERSION=$previous_ml/" "$immich_dir/.env"
  if [ -e "$immich_dir/docker-compose.override.yml" ]; then
    sed -i "s#^    image: .*immich-server.*#    image: $previous_image#" "$immich_dir/docker-compose.override.yml"
  fi
  log "loading the pre-upgrade dump into a fresh PostgreSQL 14"
  "${compose[@]}" up -d database
  pg_ready_after_init || die "PostgreSQL 14 did not finish initialising the fresh directory"
  local restore_log="$state_dir/rollback-restore-$stamp.log" rc=0 unexpected
  docker exec -i "$pg_container" psql -U postgres -d postgres -q < "$dump" > "$restore_log" 2>&1 || rc=$?
  [ "$rc" = 0 ] || die "psql exited $rc while restoring; see $restore_log"
  unexpected=$(grep -E 'ERROR|FATAL|connection to server was lost|server closed the connection' "$restore_log" |
    grep -vE 'current user cannot be dropped|role "postgres" already exists' || true)
  [ -z "$unexpected" ] || die "unexpected errors restoring the dump: $unexpected"
  [ -z "$(invalid_databases)" ] || die "restore left invalid databases: $(invalid_databases)"
  [ "$(asset_count)" = "$(cat "$state_dir/assets.$last")" ] || die "restored $(asset_count) assets, expected $(cat "$state_dir/assets.$last")"
  "${compose[@]}" up -d
  server_answers || die "Immich did not answer after the rollback"
  if [ "$manage_units" = 1 ] && [ -e "/usr/local/sbin/immich-vault.bak-$last" ]; then
    log "the v4-aware vault script stays installed: it also works on v3"
  fi
  log "rolled back to $previous_image with the database as it was at $last; uploads after the upgrade are still on disk and in the vault"
}

case "${1:-}" in
  preflight) [ "$#" -eq 2 ] || usage; preflight "$2" ;;
  upgrade) [ "$#" -eq 2 ] || usage; upgrade "$2" ;;
  verify) verify ;;
  rollback) [ "$#" -eq 3 ] || usage; rollback "$2" "$3" ;;
  *) usage ;;
esac
