#!/usr/bin/env bash

set -euo pipefail

stamp="build/ios_checkout.stamp"

inputs_digest() {
  git ls-files -z ios pubspec.yaml pubspec.lock mise.toml ../mise.lock \
    | xargs -0 shasum \
    | shasum \
    | cut -d ' ' -f 1
}

staleness() {
  local flutter_root
  flutter_root="$(sed -n 's/^FLUTTER_ROOT=//p' ios/Flutter/Generated.xcconfig 2>/dev/null || true)"

  if [[ -z $flutter_root ]]; then
    echo "misconfigured FLUTTER_ROOT"
  elif [[ ! -d $flutter_root ]]; then
    echo "the Flutter SDK has changed"
  elif ! cmp -s ios/Podfile.lock ios/Pods/Manifest.lock; then
    echo "Cocoapods out of sync"
  elif [[ ! -f $stamp ]]; then
    echo "first checkout"
  elif [[ $(<"$stamp") != "$(inputs_digest)" ]]; then
    echo "tracked build state has changed"
  else
    return 1
  fi
}

[[ $(uname) == Darwin ]] || exit 0

if ! reason="$(staleness)"; then
  exit 0
fi

echo "Reconciling iOS project: $reason"
flutter build ios --config-only --debug

mkdir -p "$(dirname "$stamp")"
inputs_digest > "$stamp"
