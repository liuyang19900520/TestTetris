#!/usr/bin/env bash
# Signs only the Starwell app and uploads it. Invoked after iOS CI succeeds.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_OS:-} == macOS ]] || { echo "Requires the macOS GitHub runner"; exit 1; }
case ${GITHUB_EVENT_NAME:-} in
  workflow_run|workflow_dispatch) ;;
  *) echo "Unexpected event ${GITHUB_EVENT_NAME:-}"; exit 1 ;;
esac
for k in TEAM_ID BUNDLE_ID CERT_P12_B64 CERT_PASSWORD PROFILE_B64 ASC_KEY_B64 ASC_KEY_ID ASC_ISSUER_ID; do
  [[ -n ${!k:-} ]] || { echo "Missing testflight configuration: $k"; exit 1; }
done
umask 077
tmp=$(mktemp -d "$RUNNER_TEMP/starwell.XXXXXX")
kc="$tmp/sign.keychain-db"
profile=""
cleanup() {
  git checkout -- iOS/Starwell.xcodeproj/project.pbxproj >/dev/null 2>&1 || true
  security delete-keychain "$kc" >/dev/null 2>&1 || true
  if [[ -n "$profile" ]]; then rm -f "$profile"; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
printf '%s' "$CERT_P12_B64" | base64 -D > "$tmp/dist.p12"
printf '%s' "$PROFILE_B64" | base64 -D > "$tmp/app.mobileprovision"
printf '%s' "$ASC_KEY_B64" | base64 -D > "$tmp/AuthKey.p8"
unset CERT_P12_B64 PROFILE_B64 ASC_KEY_B64
security cms -D -i "$tmp/app.mobileprovision" > "$tmp/profile.plist"
build=$(date -u +%Y%m%d%H%M%S)
uuid=$(BUILD_NUMBER="$build" python3 - "$tmp" <<'PY'
import plistlib,os,sys,datetime,uuid
path=sys.argv[1]
p=plistlib.load(open(path+'/profile.plist','rb'))
team,bundle=os.environ['TEAM_ID'],os.environ['BUNDLE_ID']
e=p['Entitlements']
if team not in p['TeamIdentifier'] or e['application-identifier']!=p['ApplicationIdentifierPrefix'][0]+'.'+bundle: raise SystemExit('Team or bundle mismatch')
if p['ExpirationDate']<=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) or p.get('ProvisionedDevices') or e.get('get-task-allow') or p.get('ProvisionsAllDevices'): raise SystemExit('Provide a current App Store profile')
u=str(uuid.UUID(p['UUID'])).lower()
plistlib.dump(dict(method='app-store-connect',destination='upload',teamID=team,signingStyle='manual',signingCertificate='Apple Distribution',provisioningProfiles={bundle:u},manageAppVersionAndBuildNumber=False,uploadSymbols=True),open(path+'/options.plist','wb'))
print(u)
PY
)
pw=$(openssl rand -hex 24)
security create-keychain -p "$pw" "$kc"
security set-keychain-settings -lut 3000 "$kc"
security unlock-keychain -p "$pw" "$kc"
security import "$tmp/dist.p12" -k "$kc" -P "$CERT_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
unset CERT_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pw" "$kc" >/dev/null
security list-keychains -d user -s "$kc"
security find-identity -v -p codesigning "$kc" | grep -q 'Apple Distribution'
dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$dir"
profile="$dir/$uuid.mobileprovision"
cp "$tmp/app.mobileprovision" "$profile"
TEAM_ID="$TEAM_ID" PROFILE_UUID="$uuid" BUILD_NUMBER="$build" python3 - <<'PY'
from pathlib import Path
import os
path = Path("iOS/Starwell.xcodeproj/project.pbxproj")
text = path.read_text()
start = text.find("0F69B6FB40824B2A905F0027 /* Release */")
end = text.find("0F69B6FB40824B2A905F0028 /* Debug */", start)
if start < 0 or end < 0:
    raise SystemExit("Could not find the app Release settings")
block = text[start:end]
if "PRODUCT_BUNDLE_IDENTIFIER = game.starwell.play;" not in block:
    raise SystemExit("Release settings are not the Starwell app")
replacements = {
    'CODE_SIGN_IDENTITY = "-";': 'CODE_SIGN_IDENTITY = "Apple Distribution";',
    "CODE_SIGN_STYLE = Automatic;": "CODE_SIGN_STYLE = Manual;",
    "CODE_SIGNING_REQUIRED = NO;": "CODE_SIGNING_REQUIRED = YES;",
    "CURRENT_PROJECT_VERSION = 2;": f"CURRENT_PROJECT_VERSION = {os.environ['BUILD_NUMBER']};",
    'DEVELOPMENT_TEAM = "";': f"DEVELOPMENT_TEAM = {os.environ['TEAM_ID']};",
}
for old, new in replacements.items():
    if old not in block:
        raise SystemExit(f"Missing setting {old}")
    block = block.replace(old, new, 1)
needle = "PRODUCT_BUNDLE_IDENTIFIER = game.starwell.play;"
block = block.replace(needle, needle + f"\n\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = {os.environ['PROFILE_UUID']};", 1)
path.write_text(text[:start] + block + text[end:])
PY
xcodebuild -project iOS/Starwell.xcodeproj -scheme Starwell -configuration Release -destination 'generic/platform=iOS' -archivePath "$tmp/App.xcarchive" archive
app="$tmp/App.xcarchive/Products/Applications/Starwell.app"
codesign --verify --deep --strict "$app"
cmp Models/value-v1.json "$app/value-v1.json"
cmp Models/manifest.json "$app/manifest.json"
xcodebuild -exportArchive -archivePath "$tmp/App.xcarchive" -exportOptionsPlist "$tmp/options.plist" -exportPath "$tmp/export" -authenticationKeyPath "$tmp/AuthKey.p8" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
git checkout -- iOS/Starwell.xcodeproj/project.pbxproj
echo "Upload submitted for $GITHUB_SHA build $build. Verify processing in App Store Connect." >> "$GITHUB_STEP_SUMMARY"
