#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

server_files=()
web_files=()
medium_files=()
mobile_files=()
for p in "$@"; do
  case "$p" in
    server/test/medium/*) medium_files+=("${p#server/}") ;;
    server/*) server_files+=("${p#server/}") ;;
    web/*) web_files+=("${p#web/}") ;;
    mobile/*) mobile_files+=("${p#mobile/}") ;;
    *) echo "fast: ignoring path outside server/, web/ and mobile/: $p" >&2 ;;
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

flutter_bin="${FORK_FLUTTER_BIN:-/data/tools/flutter-3.47.9/bin}"
codegen_stamps="mobile/.dart_tool/fork-codegen"

inputs_digest() { find "$@" -type f -print0 2>/dev/null | sort -z | xargs -0 sha1sum | sha1sum | cut -d' ' -f1; }

codegen_step() {
  local name="$1" output="$2" digest="$3"
  shift 3
  local stamp="$codegen_stamps/$name"
  if [ -e "$output" ] && [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$digest" ]; then return 0; fi
  echo "fast: mobile codegen: $name" >&2
  "$@"
  mkdir -p "$codegen_stamps"
  printf '%s\n' "$digest" >"$stamp"
}

openapi_generator_shim() {
  local shim_dir
  shim_dir="$(mktemp -d)"
  printf '#!/usr/bin/env bash\nexec npx -y @openapitools/openapi-generator-cli@2.20.0 "$@"\n' >"$shim_dir/openapi-generator-cli"
  chmod +x "$shim_dir/openapi-generator-cli"
  printf '%s\n' "$shim_dir"
}

generate_openapi_dart() {
  local shim_dir
  shim_dir="$(openapi_generator_shim)"
  (cd open-api && PATH="$shim_dir:$PATH" bash ./bin/generate-dart-sdk.sh)
  rm -rf "$shim_dir"
}

mobile_pub_get() { (cd mobile && flutter pub get --enforce-lockfile && node ./scripts/build_runner_patch.mjs); }
mobile_pigeon() { (cd mobile && for f in pigeon/*.dart; do dart run pigeon --input "$f"; done && dart format lib/platform/); }
mobile_translations() {
  (cd mobile && dart run easy_localization:generate -S ../i18n && dart format lib/generated/codegen_loader.g.dart \
    && dart run bin/generate_keys.dart && dart format lib/generated/translations.g.dart)
}
mobile_drift_steps() { (cd mobile && dart run drift_dev make-migrations); }
mobile_drift_schema() {
  (cd mobile && dart run drift_dev schema generate --data-classes --companions drift_schemas/main/ test/drift/main/generated/)
}
mobile_build_runner() { (cd mobile && dart run build_runner build && dart format lib/routing/router.gr.dart); }

mobile_sources_digest() {
  find mobile/lib -name '*.dart' ! -name '*.g.dart' ! -name '*.drift.dart' ! -name '*.freezed.dart' \
    ! -name '*.gr.dart' ! -name '*.steps.dart' -print0 | sort -z | xargs -0 sha1sum | sha1sum | cut -d' ' -f1
}

mobile_codegen() {
  codegen_step openapi-dart mobile/generated/openapi/lib/api.dart \
    "$(inputs_digest open-api/immich-openapi-specs.json open-api/templates open-api/patch open-api/bin)" generate_openapi_dart
  codegen_step pub-get mobile/.dart_tool/package_config.json \
    "$(inputs_digest mobile/pubspec.yaml mobile/pubspec.lock mobile/generated/openapi/pubspec.yaml)" mobile_pub_get
  codegen_step pigeon mobile/lib/platform/native_sync_api.g.dart "$(inputs_digest mobile/pigeon)" mobile_pigeon
  codegen_step translations mobile/lib/generated/translations.g.dart "$(inputs_digest i18n)" mobile_translations
  codegen_step drift-steps mobile/lib/data/db/main/database.steps.dart \
    "$(inputs_digest mobile/drift_schemas/main mobile/lib/data/db)" mobile_drift_steps
  codegen_step drift-schema mobile/test/drift/main/generated/schema.dart \
    "$(inputs_digest mobile/drift_schemas/main)" mobile_drift_schema
  codegen_step build-runner mobile/lib/routing/router.gr.dart \
    "$(mobile_sources_digest)-$(inputs_digest mobile/pubspec.yaml mobile/build.yaml)" mobile_build_runner
}

if [ "${#mobile_files[@]}" -gt 0 ]; then
  export PATH="$flutter_bin:$PATH"
  mobile_codegen
  (
    cd mobile
    mapfile -t present < <(existing "${mobile_files[@]}")
    if [ "${#present[@]}" -gt 0 ]; then
      mapfile -t dart_paths < <(printf '%s\n' "${present[@]}" | grep -E '(\.dart$|^(lib|test|integration_test)(/|$))' || true)
      if [ "${#dart_paths[@]}" -gt 0 ]; then
        dart format --set-exit-if-changed --output=none "${dart_paths[@]}"
        dart analyze --fatal-infos "${dart_paths[@]}"
      fi
      mapfile -t test_paths < <(printf '%s\n' "${present[@]}" | grep -E '^test(/|$)' || true)
      if [ "${#test_paths[@]}" -gt 0 ]; then flutter test "${test_paths[@]}"; fi
    fi
  )
fi
