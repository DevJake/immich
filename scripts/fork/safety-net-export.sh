#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: safety-net-export.sh --server URL [--session-file PATH | --api-key-file PATH] [--user USER_ID] [--out DIR] [--list-only]

Lists and downloads every safety-net asset of one account through the Immich API.
Safety-net assets are the burst frames nobody picked and the iCloud Shared Album items
from a phone. They are hidden from every normal view and are kept only so they can be
restored. Photos that are simply in no album upload normally and are not listed here.

Secrets never go on the command line, where other users can read them in ps. Give
exactly one of:
  IMMICH_SESSION_TOKEN     An admin's session token (the immich_access_token cookie, or
  --session-file PATH      a login accessToken), in the environment or in a file only
                           you can read (chmod 600). Needed for --user.
  IMMICH_API_KEY           An admin's API key with timeline.read and asset.download, in
  --api-key-file PATH      the environment or in a chmod 600 file. An API key can only
                           export the admin's own safety net.
--session and --api-key are no longer accepted.

Options:
  --server URL       Immich server, for example https://photos.example.com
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
  safety-net-export.sh --server https://photos.example.com --session-file ~/.immich-session \
    --user 6c1f1c86-4c2b-4b8a-9d55-2f1f0c1e7a10 --out ~/restore/loui
  IMMICH_API_KEY="$(pass immich/api-key)" safety-net-export.sh --server https://photos.example.com --list-only
EOF
}

fail() {
  printf 'safety-net-export: %s\n' "$1" >&2
  exit "${2:-1}"
}

refuse_secret_argument() {
  fail "$1 is no longer accepted: a secret on the command line is visible to every user in ps. Set $2 in the environment, or put the secret in a file only you can read (chmod 600) and pass $1-file PATH" 2
}

secret_file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"
}

read_secret_file() {
  [ -f "$1" ] && [ -r "$1" ] || fail "cannot read the secret file $1" 2
  local mode
  mode="$(secret_file_mode "$1")"
  [ $((8#$mode & 8#077)) -eq 0 ] || fail "the secret file $1 can be read by other users (mode $mode): chmod 600 $1" 2
  tr -d '\r\n' <"$1"
}

server=""
session="${IMMICH_SESSION_TOKEN:-}"
api_key="${IMMICH_API_KEY:-}"
session_file=""
api_key_file=""
user=""
out=""
list_only=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --server) server="${2:-}"; shift 2 ;;
    --session) refuse_secret_argument --session IMMICH_SESSION_TOKEN ;;
    --api-key) refuse_secret_argument --api-key IMMICH_API_KEY ;;
    --session-file) session_file="${2:-}"; shift 2 ;;
    --api-key-file) api_key_file="${2:-}"; shift 2 ;;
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
[ -z "$session_file" ] || session="$(read_secret_file "$session_file")" || exit $?
[ -z "$api_key_file" ] || api_key="$(read_secret_file "$api_key_file")" || exit $?
[ -n "$session" ] || [ -n "$api_key" ] || {
  usage >&2
  fail "a session token or API key is required: set IMMICH_SESSION_TOKEN or IMMICH_API_KEY, or pass --session-file or --api-key-file" 2
}
[ -z "$session" ] || [ -z "$api_key" ] || fail "give a session token or an API key, not both" 2
[ -z "$user" ] || [ -n "$session" ] || fail "--user needs a session token: view-as cannot start from an API key" 2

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
