#!/usr/bin/env bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(git -C "$here" rev-parse --show-toplevel)"
work="${E2E_WORK:?set E2E_WORK to a scratch directory}"
plan="$here/seed-plan.json"
app_bundle_id="${E2E_APP_BUNDLE_ID:-app.futo.immich.debug}"
seed_bundle_id="app.immich.e2e.photokit-seed"

with_deadline() {
  local seconds="$1"
  shift
  perl -e 'alarm shift; exec @ARGV or die "exec failed: $!"' "$seconds" "$@"
}

photos="$work/photos"
HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install exiftool
mkdir -p "$photos" "$work/logs"

assets_commit="$(git -C "$root" ls-tree HEAD e2e/test-assets | awk '{print $3}')"
curl -fsSL --retry 3 -o "$work/base.heic" \
  "https://raw.githubusercontent.com/immich-app/test-assets/$assets_commit/formats/heic/IMG_2682.heic"

cat >"$work/burst.exiftool-config" <<'PERL'
%Image::ExifTool::UserDefined = (
    'Image::ExifTool::Apple::Main' => {
        0x000b => { Name => 'BurstUUID', Writable => 'string', Preferred => 1, Permanent => 0 },
    },
);
1;
PERL

jq -c '.photos[]' "$plan" | while read -r photo; do
  file="$(jq -r .file <<<"$photo")"
  taken="$(jq -r .taken <<<"$photo")"
  burst="$(jq -r '.burst // empty' <<<"$photo")"
  cp "$work/base.heic" "$photos/$file"
  tags=(-DateTimeOriginal="$taken" -CreateDate="$taken" -ModifyDate="$taken" -OffsetTimeOriginal=+00:00
    -Apple:ImageUniqueID="$(uuidgen)")
  if [ -n "$burst" ]; then
    tags+=(-Apple:BurstUUID="$burst")
  fi
  exiftool -config "$work/burst.exiftool-config" -q -overwrite_original "${tags[@]}" "$photos/$file"
done
exiftool -q -q -s -T -FileName -DateTimeOriginal -Apple:BurstUUID -Apple:ImageUniqueID "$photos"/*.heic

runtime="$(xcrun simctl list runtimes available -j | jq -r '[.runtimes[] | select(.platform == "iOS")] | sort_by(.version | split(".") | map(tonumber)) | last | .identifier')"
udid="$(xcrun simctl list devices available -j |
  jq -r --arg rt "$runtime" '.devices[$rt] // [] | map(select(.name | test("^iPhone [0-9]+( Pro)?$"))) | first | .udid // empty')"
if [ -z "$udid" ]; then
  udid="$(xcrun simctl list devices available -j | jq -r --arg rt "$runtime" '.devices[$rt] | map(select(.name | startswith("iPhone"))) | first | .udid')"
fi
echo "Simulator $udid on $runtime"
xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
xcrun simctl erase "$udid"
boot() {
  xcrun simctl boot "$udid"
  with_deadline 600 xcrun simctl bootstatus "$udid" -b >>"$work/logs/bootstatus.log" 2>&1
}

boot
runtime_root="$(xcrun simctl list runtimes available -j | jq -r --arg id "$runtime" '.runtimes[] | select(.identifier == $id) | .runtimeRoot')"
photos_settings="$runtime_root/System/Library/PreferenceBundles/MobileSlideShowSettings.bundle"
find "$photos_settings" -name '*.plist' | while read -r plist; do
  plutil -convert json -o - "$plist" 2>/dev/null |
    jq -c '.. | objects | select((.label? // "" | tostring | test("CONTENT_PRIVACY|HIDDEN_ALBUM")) or (.id? // "" | tostring | test("Hidden|Privacy")))' 2>/dev/null || true
done | tee "$work/logs/photos-settings.jsonl"
jq -r 'select(.label == "CONTENT_PRIVACY_SWITCH_FACEID" or .label == "CONTENT_PRIVACY_SWITCH") | select(.key and .defaults) | "\(.defaults) \(.key)"' \
  "$work/logs/photos-settings.jsonl" | sort -u | while read -r domain key; do
  echo "Turning off the Hidden album lock: $domain $key"
  xcrun simctl spawn "$udid" defaults write "$domain" "$key" -bool false
done
for bundle in "$seed_bundle_id" "$app_bundle_id"; do
  xcrun simctl privacy "$udid" grant photos "$bundle"
  xcrun simctl privacy "$udid" grant photos-add "$bundle"
done
xcrun simctl shutdown "$udid"

tcc="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Library/TCC/TCC.db"
echo "TCC rows written by simctl:"
sqlite3 "$tcc" "SELECT service, client, client_type, auth_value, auth_reason, auth_version FROM access WHERE service LIKE 'kTCCServicePhotos%';"
for bundle in "$seed_bundle_id" "$app_bundle_id"; do
  for service in kTCCServicePhotos kTCCServicePhotosAdd; do
    sqlite3 "$tcc" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags, last_modified) VALUES ('$service', '$bundle', 0, 2, 2, 2, 0, CAST(strftime('%s','now') AS INTEGER));"
  done
done
sqlite3 "$tcc" "SELECT service, client, client_type, auth_value, auth_reason, auth_version FROM access WHERE service LIKE 'kTCCServicePhotos%';"
boot

echo "Adding the seed photos"
library_photos=()
for photo in "$photos"/*.heic; do
  if ! jq -e --arg f "$(basename "$photo")" '.hide | index($f)' "$plan" >/dev/null; then
    library_photos+=("$photo")
  fi
done
retry_pause=10
for photo in "${library_photos[@]}"; do
  for attempt in 1 2 3 4 5 6; do
    if with_deadline 60 xcrun simctl addmedia "$udid" "$photo"; then
      break
    fi
    if [ "$attempt" = 6 ]; then
      echo "Could not add $photo to the simulator photo library" >&2
      exit 1
    fi
    sleep "$retry_pause"
  done
done
sleep 5

seed_app="$work/PhotoKitSeed.app"
rm -rf "$seed_app"
mkdir -p "$seed_app"
cp "$here/photokit-seed/Info.plist" "$seed_app/Info.plist"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -O \
  -target "$(uname -m)-apple-ios16.0-simulator" \
  -o "$seed_app/PhotoKitSeed" "$here/photokit-seed/main.swift"
codesign --force --sign - "$seed_app"
echo "Installing the PhotoKit seed helper"
with_deadline 120 xcrun simctl install "$udid" "$seed_app"

container="$(xcrun simctl get_app_container "$udid" "$seed_bundle_id" data)"
mkdir -p "$container/Documents"
jq -r '.hide[]' "$plan" | while read -r file; do
  cp "$photos/$file" "$container/Documents/$file"
done

echo "Running the PhotoKit seed helper"
with_deadline 180 xcrun simctl launch --console-pty --terminate-running-process "$udid" "$seed_bundle_id" "$(jq -c . "$plan")" \
  | tee "$work/logs/photokit-seed.log"
report_line="$(grep -a 'E2E-SEED-REPORT ' "$work/logs/photokit-seed.log" | tail -n 1 | tr -d '\r')"
if [ -z "$report_line" ]; then
  echo "The PhotoKit seed helper produced no report; TCC said:" >&2
  xcrun simctl spawn "$udid" log show --last 5m --style compact --predicate 'process == "tccd" OR subsystem == "com.apple.TCC"' 2>&1 |
    grep -i -E 'photo|seed' | tail -n 60 >&2 || true
  exit 1
fi
printf '%s' "${report_line#E2E-SEED-REPORT }" | base64 --decode >"$work/seed-report.json"
jq . "$work/seed-report.json"


checksums="{}"
for photo in "$photos"/*.heic; do
  checksums="$(jq -c --arg f "$(basename "$photo")" --arg c "$(openssl dgst -sha1 -binary "$photo" | base64)" '. + {($f): $c}' <<<"$checksums")"
done
jq -c --argjson sums "$checksums" '.photos |= map(. + {checksum: $sums[.file]})' "$plan" >"$work/seed-plan-with-checksums.json"

{
  echo "E2E_UDID=$udid"
  echo "E2E_SEED_REPORT_B64=$(base64 <"$work/seed-report.json" | tr -d '\n')"
  echo "E2E_SEED_PLAN_B64=$(base64 <"$work/seed-plan-with-checksums.json" | tr -d '\n')"
} >"$work/simulator.env"
