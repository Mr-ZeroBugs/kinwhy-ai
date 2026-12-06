#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(dirname "$SCRIPT_DIR")"
DEST="$IOS_DIR/Frameworks"
NUPKG_URL="https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.32.0/microsoft.ml.onnxruntime.1.32.0.nupkg"

if [ -d "$DEST/onnxruntime.xcframework" ]; then
  echo "onnxruntime.xcframework already exists at $DEST/onnxruntime.xcframework"
  exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Downloading Microsoft.ML.OnnxRuntime 1.32.0 from NuGet..."
curl -fSL "$NUPKG_URL" -o "$TMP_DIR/ort.nupkg"

echo "Extracting runtimes/ios/native/onnxruntime.xcframework.zip..."
unzip -q -j "$TMP_DIR/ort.nupkg" "runtimes/ios/native/onnxruntime.xcframework.zip" -d "$TMP_DIR"

mkdir -p "$DEST"
unzip -q -o "$TMP_DIR/onnxruntime.xcframework.zip" -d "$DEST"
echo "Installed $DEST/onnxruntime.xcframework"
