#!/usr/bin/env bash
# Generate fixtures, then run the test suite.
#
# Quiet by default: the full xcodebuild log goes to /tmp/ampx_tests.log and only
# failures plus a one-line summary reach stdout. A green run of several hundred
# tests should print ~3 lines, not several thousand — reading those thousands of
# "Test case ... passed" lines is pure cost for an agent and pure scrollback for you.
# Pass --verbose to stream the raw log instead.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

LOG=/tmp/ampx_tests.log
VERBOSE=false
XCODEBUILD_ARGS=()
MODE=full
PERFORMANCE=(
    LibraryPerformanceTests
    LibraryModuleContentTests/testSelectAllEnqueuesInDisplayOrder
    AmpXMiniVisualizerPerformanceTests
    MixFeaturesTests/testMatchesAreFast
)
INTEGRATION=(
    AudioPlayerTests AudioPlayerTransitionTests TransportBehaviorTests PlaybackIntegrationTests
    LightsControllerTests LightsMIDITests RekordboxFollowerTests
    AmpXMiniVisualizerMetalTests AmpXReferenceRenderingTests
    HelpShowMeTests HelpWindowTests
    RekordboxDatabaseTests RekordboxRatingSyncTests RekordboxDirectCollectionTests
    SQLCipherConnectionTests RekordboxTrackLookupTests RekordboxSyncTests
    RekordboxPhraseSyncTests RekordboxExporterTests
    LibraryEngineIntegrationTests LibraryWatcherTests TagWriteServiceTests TrackRatingsTests
    LibraryEngineTests/testRatingsGoToTheDatabaseInsteadOfTheXML
    LibraryEngineTests/testImportedTrackLeavesFromAmpX
    LibraryEngineTests/testUnknownDatabaseGoesBackToANewerExport
    LibraryEngineTests/testNewFileGetsItsDataWithoutAnExport
    LibraryIdentityTests/testInterruptionAtEveryBatchBoundaryMatchesUninterrupted
    LibraryRetryPropertyTests/testInterruptedRetryMatchesUninterruptedForAllSmallInventories
    TrackFollowerTests/testFollowsAccuratelyForAMinute
    TrackFollowerTests/testFollowsASlowPitchChange
    TrackFollowerTests/testSilenceIsPauseAndResumeContinues
    TrackFollowerTests/testAResumeIsFoundInTwoSeconds
    TrackFollowerTests/testAResumeTooShortToFindMovesThePause
    TrackFollowerTests/testAShortGapKeepsThePlace
    TrackFollowerTests/testHoldsThroughASecondTrackAndSwitches
    TrackFollowerTests/testNeverMovesOnAWeakMatch
    TrackFollowerTests/testHoldEndsAfterTwentySeconds
    TrackFollowerTests/testUnknownSoundIsNeverFollowed
    TrackFollowerTests/testTracksThatStayKeepTheirPlace
)

select_mode() {
    if [[ "$MODE" != full && "$MODE" != "$1" ]]; then
        echo "Choose one test mode. Use --help for options." >&2
        exit 2
    fi
    MODE=$1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --quick|--performance|--integration)
            select_mode "${1#--}"
            shift
            ;;
        --suite)
            select_mode suite
            if [[ ! ${2:-} =~ ^[a-zA-Z_][a-zA-Z_0-9]*$ ]]; then
                echo "Expected a suite name after --suite" >&2
                exit 2
            fi
            XCODEBUILD_ARGS+=("-only-testing:AmpXTests/$2")
            shift 2
            ;;
        --verbose)
            VERBOSE=true
            shift
            ;;
        --help)
            echo "Usage: ./scripts/run-tests.sh [mode] [--verbose] [-- <xcodebuild args>]"
            echo ""
            echo "Choose one mode or omit it for the full suite."
            echo "  --quick       Run development tests"
            echo "  --integration Run longer integration and exhaustive tests"
            echo "  --performance Run benchmarks"
            echo "  --suite NAME  Run a specific XCTest class (repeatable)"
            echo "  --verbose     Stream the full xcodebuild log to stdout"
            echo "  --help        Show this help message"
            echo ""
            echo "Full log is always written to ${LOG}"
            exit 0
            ;;
        --)
            shift
            XCODEBUILD_ARGS+=("$@")
            break
            ;;
        *)
            XCODEBUILD_ARGS+=("$1")
            shift
            ;;
    esac
done

case "$MODE" in
    quick)
        for test in "${INTEGRATION[@]}" "${PERFORMANCE[@]}"; do
            XCODEBUILD_ARGS+=("-skip-testing:AmpXTests/$test")
        done
        ;;
    integration|performance)
        if [[ "$MODE" == integration ]]; then
            SELECTED=("${INTEGRATION[@]}")
        else
            SELECTED=("${PERFORMANCE[@]}")
        fi
        for test in "${SELECTED[@]}"; do
            XCODEBUILD_ARGS+=("-only-testing:AmpXTests/$test")
        done
        ;;
esac

"$ROOT_DIR/scripts/generate-fixtures.sh" >/tmp/ampx_fixtures.log 2>&1 \
    || { echo "❌ fixture generation failed — see /tmp/ampx_fixtures.log"; tail -20 /tmp/ampx_fixtures.log; exit 1; }

ARCH="$(uname -m)"
case "$ARCH" in
    arm64|x86_64) ;;
    *)
        echo "Unsupported macOS architecture for tests: $ARCH" >&2
        exit 1
        ;;
esac

# With one test process per core, tests that wait for something time out.
WORKERS=(-parallel-testing-worker-count 3)
if [[ " ${XCODEBUILD_ARGS[*]-} " == *" -parallel-testing-"* ]]; then
    WORKERS=()
elif [[ "$MODE" == performance ]]; then
    # Do not measure a benchmark while other workers compete for resources.
    WORKERS=(-parallel-testing-enabled NO)
fi

run_tests() {
    xcodebuild test \
        -project AmpX.xcodeproj \
        -scheme AmpX \
        -destination "platform=macOS,arch=${ARCH}" \
        ONLY_ACTIVE_ARCH=YES \
        ${WORKERS[@]+"${WORKERS[@]}"} \
        ${XCODEBUILD_ARGS[@]+"${XCODEBUILD_ARGS[@]}"}
}

STATUS=0
if [[ "$VERBOSE" == true ]]; then
    run_tests 2>&1 | tee "$LOG" || STATUS=$?
else
    run_tests >"$LOG" 2>&1 || STATUS=$?
fi

# Surface the signal: failing tests, compile errors, and the pass/fail tally.
if [[ $STATUS -ne 0 ]]; then
    echo "❌ tests failed — full log: $LOG"
    echo ""
    grep -E "error:|failed on|Test Case .* failed|Testing failed" "$LOG" | sort -u | head -40 || true
    echo ""
    echo "--- last 20 lines ---"
    tail -20 "$LOG"
    exit "$STATUS"
fi

PASSED=$(grep -Ec "' passed on |Test Case .* passed [(]" "$LOG" || true)
if [[ "$PASSED" == 0 && "$MODE" != full ]]; then
    echo "No tests passed. Check the test selection in $LOG." >&2
    exit 1
fi
echo "✅ tests passed (${PASSED:-0} cases) — full log: $LOG"
