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
