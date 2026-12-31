#!/bin/bash
# Makes build/updates/appcast.xml, the file where the app looks for a new release.
# It needs VERSION, UPDATE_KEY (the private key), and the result of Scripts/build-dmg.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf build/updates
mkdir build/updates
cp build/Agent-Suitcase.dmg build/updates/
.build/arm64/artifacts/sparkle/Sparkle/bin/generate_appcast --ed-key-file - \
  --download-url-prefix "https://github.com/gianfrancopiana/agent-suitcase/releases/download/v$VERSION/" \
  build/updates <<< "$UPDATE_KEY"
# The tool does not fail if the key is wrong.
grep -q "sparkle:edSignature=" build/updates/appcast.xml
echo "Built build/updates/appcast.xml"
