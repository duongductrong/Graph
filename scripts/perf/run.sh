#!/bin/bash
# Local Release benchmarks. Run from a graphical macOS session with Xcode and Python 3.
set -euo pipefail
cd "$(dirname "$0")/../.."
if (( $# > 1 )); then
    echo "Usage: $0 [local-control-repository]" >&2
    exit 2
fi
temp=$(mktemp -d "${TMPDIR:-/tmp}/graph-scale.XXXXXXXX")
trap 'rm -rf -- "$temp"' EXIT
python3 scripts/perf/fixtures.py "$temp/data" "$@"

export TEST_RUNNER_GIT_CONFIG_GLOBAL=/dev/null TEST_RUNNER_GIT_CONFIG_NOSYSTEM=1
export TEST_RUNNER_GRAPH_SCALE_DATA="$temp/data" TEST_RUNNER_GRAPH_UI_PERF=1
xcodebuild test -project Graph.xcodeproj -scheme Graph -configuration Release \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$PWD/build/Scale" \
    -disableAutomaticPackageResolution -parallel-testing-enabled NO \
    CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO ENABLE_TESTABILITY=YES \
    SWIFT_ACTIVE_COMPILATION_CONDITIONS=GRAPH_PERF \
    -only-testing:GraphTests/MonorepoPerfTests \
    -only-testing:GraphTests/ChangesPerfTests/testExpandedDiffSideBySide \
    -only-testing:GraphTests/ChangesPerfTests/testChangesListLarge \
    -only-testing:GraphTests/UIPerfTests/testSidebarLargeRefs \
    -only-testing:GraphTests/UIPerfTests/testCommitGraphLargeHistory
