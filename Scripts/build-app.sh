#!/bin/bash
# Builds "Agent Suitcase.app" with the window and the suitcase command.
# A release sets VERSION, IDENTITY (the name of a Developer ID certificate), and ARCHS.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${VERSION:-0.1.0}"
identity="${IDENTITY:--}"
# The public part of the key that signs each update. RELEASING.md explains the private part.
update_key="ynAyw1Bo+Yjy229fNqVprIWiVrdF2EogO3fGdKCBMg0="
# One build for each architecture, because of swiftlang/swift-package-manager#6969.
bins=()
for arch in ${ARCHS:-$(uname -m)}; do
  build=(swift build -c release --arch "$arch" --scratch-path ".build/$arch")
  "${build[@]}"
  bins+=("$("${build[@]}" --show-bin-path)")
done
app="build/Agent Suitcase.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources" \
  "$app/Contents/Frameworks"
lipo -create "${bins[@]/%//AgentSuitcase}" -output "$app/Contents/MacOS/AgentSuitcase"
lipo -create "${bins[@]/%//suitcase}" -output "$app/Contents/Helpers/suitcase"
sparkle="$app/Contents/Frameworks/Sparkle.framework"
# The framework is for both architectures, so the copy of one build is enough.
artifact=".build/$arch/artifacts/sparkle/Sparkle"
ditto "$artifact/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$sparkle"
cp "$artifact/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
# Only an app in a sandbox needs these services.
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"
# actool runs in a background process with a different current folder, so it needs full paths.
xcrun actool "$PWD/Icon/AppIcon.icon" --compile "$PWD/$app/Contents/Resources" \
  --app-icon AppIcon --platform macosx --minimum-deployment-target 14.0 \
  --output-partial-info-plist "$PWD/build/icon.plist" --output-format human-readable-text \
  --errors --warnings
info="$app/Contents/Info.plist"
# The file from actool already names the icon.
cp build/icon.plist "$info"
plutil -insert CFBundleName -string "Agent Suitcase" "$info"
plutil -insert CFBundleIdentifier -string com.agentsuitcase.app "$info"
plutil -insert CFBundleExecutable -string AgentSuitcase "$info"
plutil -insert CFBundlePackageType -string APPL "$info"
plutil -insert CFBundleShortVersionString -string "$version" "$info"
plutil -insert CFBundleVersion -string "$version" "$info"
plutil -insert LSMinimumSystemVersion -string 14.0 "$info"
plutil -insert NSHighResolutionCapable -bool YES "$info"
sign=(codesign --force --sign "$identity")
if [[ "$identity" != - ]]; then
  # Only a release updates itself, from the newest release on GitHub.
  plutil -insert SUFeedURL -string \
    https://github.com/gianfrancopiana/agent-suitcase/releases/latest/download/appcast.xml "$info"
  plutil -insert SUPublicEDKey -string "$update_key" "$info"
  plutil -insert SUEnableAutomaticChecks -bool YES "$info"
  plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$info"
  # Apple notarizes only an app with the hardened runtime and a secure timestamp. Without a team,
  # the hardened runtime does not let the app load Sparkle.
  sign+=(--options runtime --timestamp)
fi
# From the inside to the outside, because each signature covers the parts in it.
for part in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle" \
  "$app/Contents/Helpers/suitcase" "$app"; do
  "${sign[@]}" "$part"
done
echo "Built $app"
