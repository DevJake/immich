set positional-arguments
set shell := ["bash", "-euo", "pipefail", "-c"]
export LANG := "en_US.UTF-8"
export LC_ALL := "en_US.UTF-8"
export TZ := "UTC"

default: fast

install:
    pnpm install --frozen-lockfile
    pnpm --filter @immich/sdk --filter @immich/plugin-sdk build

open-api:
    pnpm --filter immich build
    cd server && node dist/bin/sync-open-api.js
    pnpm dlx oazapfts@7.5.0 --optimistic --argumentStyle=object --useEnumType --allSchemas open-api/immich-openapi-specs.json packages/sdk/src/fetch-client.ts
    pnpm --filter @immich/sdk build

fast *paths:
    bash scripts/fork/fast.sh "$@"

check: check-server check-web

check-server:
    just open-api
    git diff --exit-code -- open-api/immich-openapi-specs.json packages/sdk/src/fetch-client.ts
    pnpm --filter immich check:code
    pnpm --filter immich exec vitest --config test/vitest.config.mjs run
    pnpm --filter immich exec vitest --config test/vitest.config.medium.mjs run test/medium/specs/services/auth.service.spec.ts test/medium/specs/services/session.service.spec.ts test/medium/specs/services/view-as.service.spec.ts

check-web:
    pnpm --filter immich-web check:code
    pnpm --filter immich-web exec vitest run
