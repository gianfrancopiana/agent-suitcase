#!/bin/bash
# Builds "Agent Suitcase.app" for Apple silicon and Intel, and puts it in build/Agent-Suitcase.dmg.
# A release sets VERSION, IDENTITY, NOTARY_KEY (the path of the key), NOTARY_KEY_ID, and
# NOTARY_ISSUER. Without them, the image works only on this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
ARCHS="arm64 x86_64" Scripts/build-app.sh

name="Agent Suitcase"
dmg="build/Agent-Suitcase.dmg"
work=$(mktemp -d)
volume=""
clean() {
  if [[ -n "$volume" ]]; then hdiutil detach "$volume" -force -quiet || true; fi
  rm -rf "$work"
}
trap clean EXIT
# On a release machine, a scan by macOS can keep an image busy for a short time.
retry() {
  for _ in 1 2 3 4 5; do
    if "$@"; then return; fi
    sleep 3
  done
  return 1
}

mkdir "$work/files"
ditto "build/$name.app" "$work/files/$name.app"
ln -s /Applications "$work/files/Applications"
retry hdiutil create -ov -volname "$name" -srcfolder "$work/files" -fs HFS+ -format UDRW \
  "$work/draft.dmg"
volume=$(hdiutil attach "$work/draft.dmg" -nobrowse -noautoopen | sed -n 's|.*\(/Volumes/.*\)|\1|p')
# Finder finds the picture by this path.
if [[ "$volume" != "/Volumes/$name" ]]; then
  echo "Eject the other disk with the name $name, then try again." >&2
  exit 1
fi
swift Scripts/dmg-layout.swift "$volume"
rm -rf "$volume/.fseventsd"
retry hdiutil detach "$volume"
volume=""
rm -f "$dmg"
retry hdiutil convert "$work/draft.dmg" -ov -format UDZO -imagekey zlib-level=9 -o "$dmg"

if [[ "${IDENTITY:--}" != - ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$dmg"
fi
if [[ -n "${NOTARY_KEY:-}" ]]; then
  notary=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
  # The check of the status below also finds a failure of this command.
  result=$(xcrun notarytool submit "$dmg" "${notary[@]}" --wait --timeout 45m \
    --output-format json) || true
  echo "$result"
  if [[ $(plutil -extract status raw -o - - <<< "$result" || true) != Accepted ]]; then
    id=$(plutil -extract id raw -o - - <<< "$result") && xcrun notarytool log "$id" "${notary[@]}"
    exit 1
  fi
  xcrun stapler staple "$dmg"
  # The same check as on the Mac of a visitor.
  spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi
echo "Built $dmg"
