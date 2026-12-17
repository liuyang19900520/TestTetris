#!/usr/bin/env bash
# Only invoked by the trusted, manually dispatched upload job.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_REF:-} == refs/heads/main && ${GITHUB_EVENT_NAME:-} == workflow_dispatch && ${RUNNER_OS:-} == macOS ]] || { echo "Requires manual macOS main job"; exit 1; }
for k in TEAM_ID BUNDLE_ID CERT_P12_B64 CERT_PASSWORD PROFILE_B64 ASC_KEY_B64 ASC_KEY_ID ASC_ISSUER_ID; do
  [[ -n ${!k:-} ]] || { echo "Missing testflight configuration: $k"; exit 1; }
done
umask 077
tmp=$(mktemp -d "$RUNNER_TEMP/starwell.XXXXXX")
kc="$tmp/sign.keychain-db"
profile=""
cleanup() {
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
uuid=$(python3 - "$tmp" <<'PY'
import plistlib,os,sys,datetime,uuid
path=sys.argv[1]
p=plistlib.load(open(path+'/profile.plist','rb'))
team,bundle=os.environ['TEAM_ID'],os.environ['BUNDLE_ID']
e=p['Entitlements']
if team not in p['TeamIdentifier'] or e['application-identifier']!=p['ApplicationIdentifierPrefix'][0]+'.'+bundle: raise SystemExit('Team or bundle mismatch')
if p['ExpirationDate']<=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) or p.get('ProvisionedDevices') or e.get('get-task-allow') or p.get('ProvisionsAllDevices'): raise SystemExit('Provide a current App Store profile')
u=str(uuid.UUID(p['UUID'])).upper()
plistlib.dump(dict(method='app-store-connect',destination='upload',teamID=team,signingStyle='manual',signingCertificate='Apple Distribution',provisioningProfiles={bundle:u},manageAppVersionAndBuildNumber=True,uploadSymbols=True),open(path+'/options.plist','wb'))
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
test ! -f "$dir/$uuid.mobileprovision"
profile="$dir/$uuid.mobileprovision"
cp "$tmp/app.mobileprovision" "$profile"
xcodebuild -project iOS/Starwell.xcodeproj -scheme Starwell -configuration Release -destination 'generic/platform=iOS' -archivePath "$tmp/App.xcarchive" DEVELOPMENT_TEAM="$TEAM_ID" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Distribution" PROVISIONING_PROFILE_SPECIFIER="$uuid" CURRENT_PROJECT_VERSION="$GITHUB_RUN_NUMBER.$GITHUB_RUN_ATTEMPT" archive
app="$tmp/App.xcarchive/Products/Applications/Starwell.app"
codesign --verify --deep --strict "$app"
cmp Models/value-v1.json "$app/value-v1.json"
cmp Models/manifest.json "$app/manifest.json"
xcodebuild -exportArchive -archivePath "$tmp/App.xcarchive" -exportOptionsPlist "$tmp/options.plist" -exportPath "$tmp/export" -authenticationKeyPath "$tmp/AuthKey.p8" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
echo "Upload submitted for $GITHUB_SHA. Verify processing in App Store Connect." >> "$GITHUB_STEP_SUMMARY"
