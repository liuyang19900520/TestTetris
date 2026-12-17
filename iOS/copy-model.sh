#!/bin/bash
set -euo pipefail
dest="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
model="${SRCROOT}/../Models/value-v1.json"
manifest="${SRCROOT}/../Models/manifest.json"
if [[ -f "$model" && -f "$manifest" ]]; then
  cp "$model" "$dest/value-v1.json"
  cp "$manifest" "$dest/manifest.json"
fi
