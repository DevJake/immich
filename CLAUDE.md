Board: immich-fork
Prefix: IMF
Glossary: none

# Immich fork (DevJake/immich)

Fork branches for the homelab Immich. The admin view-as feature lives on `feat/admin-view-as`, cut from tag `v3.2.1`. Design: Lumos `immich-admin-view-as-user-fork-design-decisions-2026-12-06`.

## Testing and gates

- Setup: `just install`. After changing a controller or DTO, `just open-api` regenerates the OpenAPI spec and `packages/sdk`.
- Agents run `just fast [paths]` and nothing heavier: never `just check`, the full suites, or extra compose stacks. Paths under `server/`, `web/`, or `server/test/medium/` narrow it; medium specs start a throwaway Postgres through testcontainers, which cleans itself up.
- The coordinator runs `gate heavy -- just check` locally, one at a time, and merges on that green. It takes over ten minutes, so a foreground tool call may run `just check-server` and `just check-web` as two gate runs instead.
- Recipes force `LANG=en_US.UTF-8` and `TZ=UTC`: upstream's web tests assert US date formats.

## Mobile comments

`mobile/` source carries no comments (Dart, Swift, Kotlin, Gradle, Objective-C headers, scripts, and Ruby files; YAML, XML, plists and ProGuard rules are not covered). `just strip-mobile-comments` removes them, keeping lint and compiler directives (`// ignore:`, `// swiftlint:`, `// swift-tools-version:` and the like) and top-of-file licence headers, and formats changed Dart files when `flutter pub get` has run; `just check-mobile-comments` lists any left as `file:line`, and `just test-strip-mobile-comments` runs its tests. Run `just install-hooks` once per clone: it writes `.git/hooks/pre-commit`, which the global `core.hooksPath` hook chains to and plain git runs directly, so `.githooks/pre-commit` checks staged `mobile/` files in both setups. Fork CI (`fork-ios.yml`) runs the same check. The weekly follow job never cherry-picks a commit titled `chore(fork): strip mobile comments`: it re-runs the strip at that point in the range and again at the end, committing under that title when anything changed.
