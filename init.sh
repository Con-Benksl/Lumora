#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

INSTALL_FLAG=""
RUN_XCODE_TEST=0

for arg in "$@"; do
  case "$arg" in
    --install)
      INSTALL_FLAG="--install"
      ;;
    --xcode-test)
      RUN_XCODE_TEST=1
      ;;
    *)
      echo "Usage: ./init.sh [--install] [--xcode-test]" >&2
      exit 2
      ;;
  esac
done

echo "=== Lumora Harness Verification ==="

echo "=== 1/4 Branding & resource checks ==="
python3 scripts/check-branding.py

echo "=== 2/4 Localization checks ==="
python3 scripts/check-localization.py

echo "=== 3/4 Lumora v3 integration checks ==="
python3 LumoraTests/check_lumora_v3.py

echo "=== 4/4 Local Swift build (zero warnings) ==="
python3 scripts/build-local.py --warnings-as-errors ${INSTALL_FLAG}

if [ "$RUN_XCODE_TEST" -eq 1 ]; then
  echo "=== Bonus: Xcode unit tests ==="
  xcodebuild test \
    -project Lumora.xcodeproj \
    -scheme Lumora \
    -configuration Debug \
    -derivedDataPath build/CI \
    -destination 'platform=macOS' \
    CODE_SIGN_IDENTITY=- \
    CODE_SIGNING_ALLOWED=YES \
    CODE_SIGNING_REQUIRED=YES
fi

echo "=== Verification Complete ==="
echo ""
echo "Next steps:"
echo "1. Read feature_list.json and session-handoff.md (if present locally)"
echo "2. Pick ONE unfinished feature and stay in scope"
echo "3. Re-run ./init.sh before claiming done"
