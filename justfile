set positional-arguments
set shell := ["bash", "-euo", "pipefail", "-c"]
export LANG := "en_US.UTF-8"
export LC_ALL := "en_US.UTF-8"
export TZ := "UTC"
native_prefix := "/data/tmp/immich-fork-native-prefix"
export PKG_CONFIG_PATH := native_prefix + "/lib/pkgconfig"
export LD_LIBRARY_PATH := native_prefix + "/lib"

default: fast

install: native-prefix
    pnpm install --frozen-lockfile
    pnpm --filter @immich/sdk --filter @immich/plugin-sdk build
    CARGO_TARGET_DIR=/data/tmp/immich-fork-native-target pnpm --filter @immich/native-core build

native-prefix:
    bash scripts/fork/native-prefix.sh {{native_prefix}}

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
    pnpm --filter immich exec vitest --config test/vitest.config.medium.mjs run test/medium/specs/services/auth.service.spec.ts test/medium/specs/services/view-as.service.spec.ts

check-web:
    pnpm --filter immich-web check:code
    pnpm --filter immich-web exec vitest run

friend_image_repo := "registry.home.arpa/immich/immich-server"

ship-friend tag:
    docker image inspect {{friend_image_repo}}:{{tag}} >/dev/null
    docker save {{friend_image_repo}}:{{tag}} | gzip -1 | ssh immich-friend 'gunzip | sudo -n docker load'
    scp -q scripts/fork/deploy-friend.sh immich-friend:/tmp/deploy-friend.sh
    ssh immich-friend "sudo -n bash /tmp/deploy-friend.sh deploy {{friend_image_repo}}:{{tag}} $(printf '%s' '{{tag}}' | sed 's/-viewas.*//')"

rollback-friend:
    scp -q scripts/fork/deploy-friend.sh immich-friend:/tmp/deploy-friend.sh
    ssh immich-friend 'sudo -n bash /tmp/deploy-friend.sh rollback'

friend-revision:
    ssh immich-friend 'sudo -n docker inspect immich_server --format "{{{{range .Config.Env}}{{{{println .}}{{{{end}}"' | sed -n 's/^IMMICH_SOURCE_COMMIT=//p'

verify-friend:
    ssh immich-friend 'test "$(curl -s -o /dev/null -w "%{http_code}" -X POST http://127.0.0.1:2283/api/view-as/exit)" = 200'

strip-mobile-comments *args:
    scripts/fork/strip-mobile-comments "$@"

check-mobile-comments:
    scripts/fork/strip-mobile-comments --check

test-strip-mobile-comments:
    uv run --quiet --no-project --with pytest --with-requirements scripts/fork/strip/requirements.txt python3 -m pytest -q -p no:cacheprovider scripts/fork/strip

install-hooks:
    bash scripts/fork/strip/install-hook.sh

install-follow:
    install -m 755 scripts/fork/follow-upstream.sh $HOME/.local/bin/immich-fork-follow

upgrade-friend-v4 tag="v4.0.0-viewas.1" action="preflight":
    docker image inspect {{friend_image_repo}}:{{tag}} >/dev/null
    ssh immich-friend 'sudo -n docker image inspect {{friend_image_repo}}:{{tag}} >/dev/null 2>&1' || docker save {{friend_image_repo}}:{{tag}} | gzip -1 | ssh immich-friend 'gunzip | sudo -n docker load'
    scp -q scripts/fork/upgrade-friend-v4.sh immich-friend:/tmp/upgrade-friend-v4.sh
    scp -q scripts/fork/friend/immich-vault immich-friend:/tmp/immich-vault.v4
    ssh immich-friend "sudo -n bash /tmp/upgrade-friend-v4.sh {{action}} {{friend_image_repo}}:{{tag}}"
