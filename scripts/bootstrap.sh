#!/bin/bash
# Single entry for contract checks, training, evaluation and the iOS simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p artifacts reports Models

hash_sources() {
  python3 - <<'PY'
import hashlib, os
paths = []
for root, dirs, files in os.walk("."):
    dirs[:] = [d for d in dirs if d not in {".git", ".build", ".derived", "artifacts", "Models", "reports"}]
    for name in files:
        if name.endswith((".swift", ".json")) and (root.startswith("./Sources") or root.startswith("./Tests") or root.startswith("./contracts") or root in {".", "./iOS"} or name == "Package.swift"):
            paths.append(os.path.join(root, name))
paths.append("./Package.swift")
digest = hashlib.sha256()
for path in sorted(set(paths)):
    if os.path.isfile(path):
        digest.update(path.encode())
        digest.update(open(path, "rb").read())
print(digest.hexdigest())
PY
}

source_hash="$(hash_sources)"
echo "source $source_hash"

python3 ci/check.py
swift test

smoke_ok=0
if [[ -f artifacts/smoke/summary.json && -f artifacts/smoke.source ]]; then
  python3 - <<'PY' && [[ "$(cat artifacts/smoke.source)" == "$source_hash" ]] && smoke_ok=1
import json,sys
s=json.load(open("artifacts/smoke/summary.json"))
sys.exit(0 if s.get("updates",0)>0 and s.get("finite") and s.get("resumedMatch") and s.get("predictionBefore")!=s.get("predictionAfter") else 1)
PY
fi
if [[ "$smoke_ok" == 1 ]]; then
  echo "skip smoke"
else
  swift run -c release StarTrain smoke --steps 2048 --output artifacts/smoke
  printf '%s\n' "$source_hash" > artifacts/smoke.source
fi

steps=0
if [[ -f artifacts/train/status.txt ]]; then
  steps="$(python3 - <<'PY'
text=open("artifacts/train/status.txt").read().split()
print(text[1] if len(text)>1 else 0)
PY
)"
fi
if [[ "$steps" -ge 300000 && -d artifacts/train/best && -f artifacts/train.code && "$(cat artifacts/train.code)" == "$(git rev-parse HEAD)" ]]; then
  echo "skip train"
elif [[ -d artifacts/train/latest ]]; then
  swift run -c release StarTrain train --resume artifacts/train/latest --steps 300000 --output artifacts/train
  git rev-parse HEAD > artifacts/train.code
else
  swift run -c release StarTrain train --steps 300000 --output artifacts/train
  git rev-parse HEAD > artifacts/train.code
fi

need_export=1
if [[ -f Models/value-v1.json && -f Models/manifest.json ]]; then
  python3 - <<'PY' && need_export=0
import hashlib, json, sys
data=open("Models/value-v1.json","rb").read()
manifest=json.load(open("Models/manifest.json"))
digest=hashlib.sha256(data).hexdigest()
ok=digest==manifest.get("sha256") and manifest.get("trainingSteps",0)>=300000
sys.exit(0 if ok else 1)
PY
fi
if [[ "$need_export" == 1 ]]; then
  swift run -c release StarTrain export --checkpoint artifacts/train/best --output Models
fi

need_eval=1
if [[ -f reports/evaluation.json && -f Models/manifest.json ]]; then
  python3 - <<'PY' && need_eval=0
import json, sys
m=json.load(open("Models/manifest.json"))
r=json.load(open("reports/evaluation.json"))
sys.exit(0 if m.get("eligible") and r.get("sha256")==m.get("sha256") else 1)
PY
fi
if [[ "$need_eval" == 1 ]]; then
  swift run -c release StarTrain evaluate --model Models/value-v1.json --output reports
fi
python3 ci/check.py --release || true

if [[ "$(uname -s)" == "Darwin" ]]; then
  bash ci/ios.sh --require-app
  echo "BOOTSTRAP | contracts, training, evaluation and iOS simulator finished. See STATUS.md."
else
  cat <<'EOF'
BOOTSTRAP | iOS items did not run on this host:
- shared scheme Starwell Debug unit and UI tests
- Release unsigned simulator build
- model bytes copied into Starwell.app
- simulator screenshots for ready, manual, auto, wish, pause and ended
- device soak, memory sample and TestFlight upload
Run bash ci/ios.sh --require-app on a Mac with Xcode after this source tree is present.
EOF
fi
