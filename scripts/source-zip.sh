#!/usr/bin/env bash
# Create a source zip without .git, build output or secrets.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/dist/AntigravityAI-Source.zip}"
mkdir -p "$(dirname "$OUT")"
(cd "$ROOT" && zip -qry "$OUT" . \
  -x ".git/*" \
  -x "Backend/data/*" \
  -x "Backend/node_modules/*" \
  -x "iOS/build/*" \
  -x "iOS/dist/*" \
  -x "dist/*" \
  -x "*.sqlite" \
  -x "*.sqlite-*" \
  -x "master.key" \
  -x "*.p12" \
  -x "*.mobileprovision" \
  -x ".DS_Store")
echo "wrote $OUT"
unzip -l "$OUT" | tail -3
