#!/usr/bin/env bash
# Builds libtinyasr.a for Apple silicon and Intel and unpacks the English model into the app
# resources, for offline mode. Needs git and Rust (https://rustup.rs). Outputs are git-ignored.
set -euo pipefail
cd "$(dirname "$0")/.."

COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
SRC=vendor/tinyasr/src
LIB=vendor/tinyasr/lib/libtinyasr.a
MODELS=Sources/LoraVoice/Resources/TinyASR
STAMP=vendor/tinyasr/.built

if [[ -f "$LIB" && -f "$MODELS/en.tzf" && "$(cat "$STAMP" 2>/dev/null)" == "$COMMIT" ]]; then
  exit 0
fi

command -v cargo >/dev/null && command -v rustup >/dev/null \
  || { echo "✗ Offline mode needs Rust: install it from https://rustup.rs" >&2; exit 1; }

if [[ ! -d "$SRC/.git" ]]; then
  git init -q "$SRC"
  git -C "$SRC" remote add origin https://github.com/dkaraush/tinyasr.git
fi
git -C "$SRC" fetch -q --depth 1 origin "$COMMIT"
git -C "$SRC" checkout -q --force "$COMMIT"

targets=(aarch64-apple-darwin x86_64-apple-darwin)
rustup target add "${targets[@]}"
libs=()
for target in "${targets[@]}"; do
  (cd "$SRC" && MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --features c-api --target "$target")
  libs+=("$SRC/target/$target/release/libtinyasr.a")
done
mkdir -p "$(dirname "$LIB")" "$MODELS"
lipo -create "${libs[@]}" -output "$LIB"

gunzip -c "$SRC/models/en-es-it-pt.tzf.gz" > "$MODELS/en.tzf"
gunzip -c "$SRC/models/silero_vad.onnx.gz" > "$MODELS/silero_vad.onnx"
gunzip -c "$SRC/models/tinypar.tpar.gz" > "$MODELS/tinypar.tpar"
cp "$SRC/LICENSE" "$MODELS/LICENSE.txt"
echo "$COMMIT" > "$STAMP"
echo "✓ TinyASR library and English model ready"
