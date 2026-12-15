#!/bin/zsh
# Latch build/test helper. Usage: ./build.sh [build|test|release]
set -e
cd "${0:A:h}"
mode=${1:-build}
common=(-project Rectangle.xcodeproj -scheme Rectangle -derivedDataPath build/dd
        CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)
case $mode in
  build)   xcodebuild "${common[@]}" -configuration Debug build ;;
  test)    xcodebuild "${common[@]}" -configuration Debug test ;;
  release) xcodebuild "${common[@]}" -configuration Release build ;;
  *) echo "usage: $0 [build|test|release]"; exit 2 ;;
esac 2>&1 | grep -E 'error:|warning: .*Fork/|Executed [0-9]+ tests, with|\*\* (BUILD|TEST) |failed \(' | grep -v '^\s*$' | uniq | tail -40
