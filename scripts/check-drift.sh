#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
quiet_run="${JON_PLATFORM:-$HOME/code/jon-platform}/scripts/quiet-run"
xcodegen generate
"$quiet_run" swiftlint lint --strict --no-cache
"$quiet_run" xcodebuild -scheme Cockpit -destination 'generic/platform=iOS' -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build
test_source_count="$(find CockpitAppTests -type f -name '*.swift' | wc -l | tr -d ' ')"
if [[ "$test_source_count" -eq 0 ]]; then
  echo 'error: check-drift.sh: CockpitAppTests has no Swift source to compile.' >&2
  exit 1
fi
python3 - <<'PYSCHEME'
import xml.etree.ElementTree as ET

scheme = ET.parse('Cockpit.xcodeproj/xcshareddata/xcschemes/Cockpit.xcscheme')
if not any(reference.get('BlueprintName') == 'CockpitTests'
           for reference in scheme.findall('./TestAction/Testables/TestableReference/BuildableReference')):
    raise SystemExit('error: check-drift.sh: Cockpit scheme does not include CockpitTests.')
PYSCHEME
"$quiet_run" xcodebuild -scheme Cockpit -destination 'generic/platform=iOS Simulator' -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing
"${JON_PLATFORM:-$HOME/code/jon-platform}/scripts/check-handoff" | awk 'NF { print "warning: " $0 }'
