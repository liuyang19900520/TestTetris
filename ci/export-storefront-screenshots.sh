#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
shopt -s nullglob
results=(artifacts/Tests-*.xcresult)
[[ ${#results[@]} -eq 1 ]] || { echo "Expected one test result bundle"; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p artifacts/storefront
xcrun xcresulttool export attachments --path "${results[0]}" --output-path "$tmp/sources"
python3 - "$tmp/sources" "$tmp/selected.tsv" <<'PY'
import json, pathlib, sys
folder, output = map(pathlib.Path, sys.argv[1:])
names = ("storefront-01-home", "storefront-02-play", "storefront-03-growth")
found = {}
for test in json.loads((folder / "manifest.json").read_text()):
    for attachment in test.get("attachments", []):
        suggested = attachment.get("suggestedHumanReadableName", "")
        for name in names:
            if suggested == name or suggested.startswith(name + "_") or suggested.startswith(name + "."):
                if name in found:
                    raise SystemExit(f"Duplicate attachment: {name}")
                path = folder / attachment["exportedFileName"]
                if path.parent != folder or not path.is_file():
                    raise SystemExit(f"Missing or invalid screenshot: {name}")
                found[name] = path
if set(found) != set(names):
    raise SystemExit(f"Missing screenshots: {set(names) - set(found)}")
output.write_text("".join(f"{name}\t{found[name]}\n" for name in names))
PY
cat >"$tmp/opaque.swift" <<'SWIFT'
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      [(1179, 2556), (1206, 2622)].contains(where: { $0.0 == image.width && $0.1 == image.height }),
      let srgb = CGColorSpace(name: CGColorSpace.sRGB),
      let canvas = CGContext(data: nil, width: image.width, height: image.height,
                             bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fatalError("Invalid screenshot or unsupported native display size: \(input.lastPathComponent)") }
let bounds = CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height))
canvas.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
canvas.fill(bounds)
canvas.draw(image, in: bounds)
guard let opaque = canvas.makeImage() else { fatalError("Cannot remove the alpha channel") }
CGImageDestinationAddImage(destination, opaque, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Cannot write PNG") }
SWIFT
xcrun swiftc "$tmp/opaque.swift" -o "$tmp/opaque"
while IFS=$'\t' read -r name source; do
    "$tmp/opaque" "$source" "artifacts/storefront/$name.png"
done <"$tmp/selected.tsv"
python3 - <<'PY'
import json, pathlib, struct
folder = pathlib.Path("artifacts/storefront")
files = sorted(folder.glob("*.png"))
assert len(files) == 3
for p in files:
    with p.open("rb") as f:
        header = f.read(26)
    assert header[:8] == b"\x89PNG\r\n\x1a\n" and header[12:16] == b"IHDR", p
    width, height, depth, color = struct.unpack(">IIBB", header[16:26])
    assert (width, height) in {(1179, 2556), (1206, 2622)} and depth == 8 and color == 2, p
    print(f"{p.name}: {width}×{height}, RGB (no alpha)")
summary = json.loads(pathlib.Path("artifacts/summary.json").read_text())
devices = [{"device": d.get("deviceName"), "os": d.get("osVersion")} for d in summary.get("devices", [])]
(folder / "capture-info.json").write_text(json.dumps({"devices": devices, "images": [p.name for p in files]}, ensure_ascii=False, indent=2) + "\n")
print("Capture devices:", devices)
PY
