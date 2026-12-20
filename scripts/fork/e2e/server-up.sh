#!/usr/bin/env bash
set -euo pipefail

root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
work="${E2E_WORK:?set E2E_WORK to a scratch directory}"
port="${E2E_PORT:-2283}"
pg_major="${E2E_PG_MAJOR:-18}"

mkdir -p "$work/media" "$work/build/geodata" "$work/logs"

export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1
brew install "postgresql@$pg_major" pgvector redis exiftool

pg_bin="$(brew --prefix "postgresql@$pg_major")/bin"
"$pg_bin/initdb" --pgdata "$work/pg" --username postgres --auth trust --encoding UTF8 >"$work/logs/initdb.log"
"$pg_bin/pg_ctl" --pgdata "$work/pg" --log "$work/logs/postgres.log" --options "-p 5432 -c fsync=off -c listen_addresses=localhost" --wait start
"$pg_bin/createdb" --username postgres --host localhost immich
redis-server --daemonize yes --port 6379 --bind 127.0.0.1 --logfile "$work/logs/redis.log"

geodata="$work/build/geodata"
printf '2026-01-01\n' >"$geodata/geodata-date.txt"
printf 'GB.ENG\tEngland\tEngland\t6269131\n' >"$geodata/admin1CodesASCII.txt"
printf 'GB.ENG.GLA\tGreater London\tGreater London\t2648110\n' >"$geodata/admin2Codes.txt"
printf '2643743\tLondon\tLondon\t\t51.50853\t-0.12574\tP\tPPLC\tGB\t\tENG\tGLA\t\t\t8961989\t\t25\tEurope/London\t2026-01-01\n' >"$geodata/cities500.txt"
printf 'GB\tGBR\t826\tUK\tUnited Kingdom\n' >"$geodata/countryInfo.txt"
cat >"$geodata/ne_10m_admin_0_countries.geojson" <<'JSON'
{"type":"FeatureCollection","features":[{"type":"Feature","properties":{"ADMIN":"United Kingdom","ADM0_A3":"GBR","TYPE":"Country"},"geometry":{"type":"Polygon","coordinates":[[[-8,49],[2,49],[2,61],[-8,61],[-8,49]]]}}]}
JSON

cd "$root"
mise --cd native install --locked
pnpm --filter @immich/sdk --filter @immich/plugin-sdk --filter @immich/native-core --filter immich install --frozen-lockfile
pnpm --filter @immich/sdk build
pnpm --filter @immich/plugin-sdk build
mise run //native:node:build
pnpm --filter immich build

cat >"$work/server.env" <<EOF
DB_HOSTNAME=localhost
DB_PORT=5432
DB_USERNAME=postgres
DB_PASSWORD=postgres
DB_DATABASE_NAME=immich
DB_VECTOR_EXTENSION=pgvector
REDIS_HOSTNAME=localhost
REDIS_PORT=6379
IMMICH_PORT=$port
IMMICH_HOST=127.0.0.1
IMMICH_MEDIA_LOCATION=$work/media
IMMICH_BUILD_DATA=$work/build
IMMICH_IGNORE_MOUNT_CHECK_ERRORS=true
IMMICH_CONFIG_MACHINE_LEARNING_ENABLED=false
IMMICH_LOG_LEVEL=log
EOF

(
  set -a
  source "$work/server.env"
  set +a
  cd "$root/server"
  nohup node dist/main.js >"$work/logs/server.log" 2>&1 &
  echo $! >"$work/server.pid"
)

for _ in $(seq 1 180); do
  if curl -fsS "http://127.0.0.1:$port/api/server/ping" >/dev/null 2>&1; then
    for probe in /api/server/version /api/server/features /.well-known/immich; do
      curl -fsS --max-time 10 "http://127.0.0.1:$port$probe"
      echo
    done
    exit 0
  fi
  if ! kill -0 "$(cat "$work/server.pid")" 2>/dev/null; then
    echo "The Immich server exited during start-up" >&2
    tail -n 200 "$work/logs/server.log" >&2
    exit 1
  fi
  sleep 2
done

echo "The Immich server did not answer /api/server/ping within six minutes" >&2
tail -n 200 "$work/logs/server.log" >&2
exit 1
