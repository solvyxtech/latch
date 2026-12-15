#!/bin/zsh
# Runs the test suite without putting anything on screen: the test host shows
# no UI (Fork.isUnitTestHost) and the six upstream classes that order windows
# in are skipped. LATCH_SNAPSHOT_DIR=dir also renders the fork's settings pages.
cd "${0:A:h}"
skips=()
for c in BlurAppearanceLiveTests FootprintAlphaDefaultsTests FootprintGeometrySynchronizationTests \
         LiquidGlassBlurTests TitleBarHitTestApplicationTests WindowActionShortcutViewTests; do
  skips+=(-skip-testing:RectangleTests/$c)
done
TEST_RUNNER_LATCH_SNAPSHOT_DIR="${LATCH_SNAPSHOT_DIR:-}" \
xcodebuild test -project Rectangle.xcodeproj -scheme Rectangle -configuration Debug -derivedDataPath build/dd \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= "${skips[@]}" "$@" > build/test-quiet.log 2>&1
rc=$?
grep -E ": error: |Failing tests:" -A4 build/test-quiet.log | grep -v '^--$' | head -30
grep -E "Test Suite '(Selected|All) tests' (passed|failed)" -A1 build/test-quiet.log | tail -1
grep -E '\*\* TEST' build/test-quiet.log
exit $rc
