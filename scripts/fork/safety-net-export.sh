#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: safety-net-export.sh --server URL (--session TOKEN | --api-key KEY) [--user USER_ID] [--out DIR] [--list-only]

Lists and downloads every safety-net asset of one account through the Immich API.
Safety-net assets are the phone's photos and videos that are in no album (non-picked
burst frames, iCloud Shared Album items). They are hidden from every normal view and
are kept only so they can be restored.

Options:
  --server URL       Immich server, for example https://photos.example.com
  --session TOKEN    An admin's session token (the immich_access_token cookie, or a
                     login accessToken). Needed for --user.
  --api-key KEY      An admin's API key with timeline.read and asset.download. An API
                     key can only export the admin's own safety net.
  --user USER_ID     Export this user's safety net. The script starts a read-only
                     view-as session for the user and ends it when it finishes.
                     Omit it to export the admin's own safety net.
  --out DIR          Directory for the files (default: ./safety-net-<USER_ID or me>).
                     Each file is saved as <asset id>-<original file name>; files that
                     are already there are skipped, so a rerun resumes.
  --list-only        Print the asset ids and download nothing.
  -h, --help         Show this help.

Each safety-net Live Photo's video is downloaded too, as its own file.

Output: one line per file ("saved PATH", "skipped PATH" or the id with --list-only),
then a summary line. Exit status is non-zero if any request fails.

Needs curl and jq.

Examples:
  safety-net-export.sh --server https://photos.example.com --session "$TOKEN" \
    --user 6c1f1c86-4c2b-4b8a-9d55-2f1f0c1e7a10 --out ~/restore/loui
  safety-net-export.sh --server https://photos.example.com --api-key "$KEY" --list-only
EOF
}

fail() {
  printf 'safety-net-export: %s\n' "$1" >&2
  exit "${2:-1}"
}

server=""
session=""
api_key=""
user=""
out=""
list_only=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --server) server="${2:-}"; shift 2 ;;
    --session) session="${2:-}"; shift 2 ;;
    --api-key) api_key="${2:-}"; shift 2 ;;
    --user) user="${2:-}"; shift 2 ;;
    --out) out="${2:-}"; shift 2 ;;
    --list-only) list_only=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; fail "unknown argument: $1" 2 ;;
  esac
done

command -v curl >/dev/null || fail "curl is not installed"
command -v jq >/dev/null || fail "jq is not installed"
[ -n "$server" ] || { usage >&2; fail "--server is required" 2; }
[ -n "$session" ] || [ -n "$api_key" ] || { usage >&2; fail "--session or --api-key is required" 2; }
[ -z "$session" ] || [ -z "$api_key" ] || fail "give --session or --api-key, not both" 2
[ -z "$user" ] || [ -n "$session" ] || fail "--user needs --session: view-as cannot start from an API key" 2

api="${server%/}/api"
out="${out:-./safety-net-${user:-me}}"
umask 077
work_dir="$(mktemp -d)"
view_as_token=""
auth_header_file="$work_dir/auth.headers"
auth_header=(-H "@$auth_header_file")

write_header_file() {
  printf '%s\n' "$2" >"$1"
  chmod 600 "$1"
}

if [ -n "$api_key" ]; then
  write_header_file "$auth_header_file" "x-api-key: $api_key"
else
  write_header_file "$auth_header_file" "Authorization: Bearer $session"
fi

end_view_as() {
  if [ -n "$view_as_token" ]; then
    write_header_file "$work_dir/view-as-exit.headers" "Cookie: immich_access_token=$view_as_token"
    curl -sS -o /dev/null -X POST -H "@$work_dir/view-as-exit.headers" "$api/view-as/exit" || true
  fi
  rm -rf "$work_dir"
}
trap end_view_as EXIT

if [ -n "$user" ]; then
  curl -sS -f -o /dev/null -D "$work_dir/view-as.headers" -X POST "${auth_header[@]}" \
    "$api/admin/users/$user/view-as" || fail "could not start viewing as $user (is the session an admin's?)"
  view_as_token="$(tr -d '\r' <"$work_dir/view-as.headers" | sed -n 's/^[Ss]et-[Cc]ookie: immich_access_token=\([^;]*\).*/\1/p' | head -n 1)"
  [ -n "$view_as_token" ] || fail "the server did not return a view-as session for $user"
  write_header_file "$auth_header_file" "Authorization: Bearer $view_as_token"
fi

get_json() {
  curl -sS -f "${auth_header[@]}" "$api/$1" || fail "request failed: GET /api/$1"
}

buckets="$(get_json 'timeline/buckets?safetyNet=true' | jq -r '.[].timeBucket')"
: >"$work_dir/ids"
: >"$work_dir/live-photo-video-ids"
for bucket in $buckets; do
  get_json "timeline/bucket?safetyNet=true&timeBucket=$bucket" >"$work_dir/bucket.json"
  jq -r '.id[]' <"$work_dir/bucket.json" >>"$work_dir/ids"
  jq -r '.livePhotoVideoId[]? | select(. != null)' <"$work_dir/bucket.json" >>"$work_dir/live-photo-video-ids"
done
total="$(wc -l <"$work_dir/ids" | tr -d ' ')"
live_photo_videos="$(wc -l <"$work_dir/live-photo-video-ids" | tr -d ' ')"

if [ "$list_only" -eq 1 ]; then
  cat "$work_dir/ids" "$work_dir/live-photo-video-ids"
  printf '%s safety-net assets and %s live photo videos\n' "$total" "$live_photo_videos"
  exit 0
fi

mkdir -p "$out"

file_name_from() {
  local encoded
  encoded="$(tr -d '\r' <"$1" | sed -n "s/^[Cc]ontent-[Dd]isposition:.*filename\*=UTF-8''\(.*\)$/\1/p" | head -n 1)"
  encoded="${encoded//+/ }"
  printf '%b' "${encoded//%/\\x}" | tr '/' '_'
}

saved=0
skipped=0
while read -r id; do
  if compgen -G "$out/$id-*" >/dev/null; then
    printf 'skipped %s\n' "$(compgen -G "$out/$id-*" | head -n 1)"
    skipped=$((skipped + 1))
    continue
  fi
  curl -sS -f "${auth_header[@]}" -D "$work_dir/$id.headers" -o "$work_dir/$id.part" "$api/assets/$id/original" \
    || fail "download failed: $id"
  name="$(file_name_from "$work_dir/$id.headers")"
  target="$out/$id-${name:-original}"
  mv "$work_dir/$id.part" "$target"
  printf 'saved %s\n' "$target"
  saved=$((saved + 1))
done < <(cat "$work_dir/ids" "$work_dir/live-photo-video-ids")

printf '%s safety-net assets and %s live photo videos: %s saved, %s already there, in %s\n' \
  "$total" "$live_photo_videos" "$saved" "$skipped" "$out"
