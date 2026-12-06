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

image_repo := "registry.home.arpa/immich/immich-server"

image tag:
    docker build -f server/Dockerfile -t {{image_repo}}:{{tag}} --build-arg BUILD_SOURCE_COMMIT=$(git rev-parse HEAD) --build-arg BUILD_SOURCE_REF=$(git rev-parse --abbrev-ref HEAD) .
    docker push {{image_repo}}:{{tag}}

ship tag:
    just image {{tag}}
    docker save {{image_repo}}:{{tag}} | gzip -1 | ssh immich-vm109 'gunzip | sudo -n docker load'
    scp -q scripts/fork/deploy-vm109.sh immich-vm109:/tmp/deploy-vm109.sh
    ssh immich-vm109 'sudo -n bash /tmp/deploy-vm109.sh deploy {{image_repo}}:{{tag}}'

deployed-revision:
    ssh immich-vm109 'sudo -n docker inspect immich_server --format "{{{{range .Config.Env}}{{{{println .}}{{{{end}}"' | sed -n 's/^IMMICH_SOURCE_COMMIT=//p'

verify-live:
    test "$(curl -sk -o /dev/null -w '%{http_code}' -X POST https://photos.home.arpa/api/view-as/exit)" = 200
    test "$(curl -sk -o /dev/null -w '%{http_code}' https://photos.home.arpa/)" = 200

rollback:
    scp -q scripts/fork/deploy-vm109.sh immich-vm109:/tmp/deploy-vm109.sh
    ssh immich-vm109 'sudo -n bash /tmp/deploy-vm109.sh rollback'

verify-upstream:
    test "$(curl -sk -o /dev/null -w '%{http_code}' https://photos.home.arpa/)" = 200
