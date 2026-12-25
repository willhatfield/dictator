#!/bin/bash
# Offline learning and speech integration checks. Supply a staged app, never
# launch the menu-bar executable. No clipboard, UI, permission or input tests.
set -euo pipefail
usage() {
    echo "Usage: Scripts/check-learning.sh /path/to/Dictator.app [--all-debug | --all-release]" >&2
    exit 2
}
[[ $# -ge 1 && $# -le 2 && -d "$1/Contents" ]] || usage
configuration=release
case "${2:-}" in
    --all-debug) configuration=debug ;;
    --all-release|"") ;;
    *) usage ;;
esac
app=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."
export DICTATOR_TEST_CONTENTS="$app/Contents"
codesign --verify --deep --strict "$app"
for file in MacOS/DictatorASR MacOS/DictatorSpelling Frameworks/libmlx.dylib; do
    codesign --verify --strict "$DICTATOR_TEST_CONTENTS/$file"
done
for file in merges.bin model.safetensors mlx.metallib; do
    [[ -s "$DICTATOR_TEST_CONTENTS/Resources/Spelling/$file" ]] ||
        { echo "Missing local spelling model component $file." >&2; exit 1; }
done
[[ -x /usr/bin/sandbox-exec ]] || { echo "Network denial requires sandbox-exec." >&2; exit 1; }
# SwiftPM enables @testable imports through the test command.
mkdir -p .bench/evaluation
tests=".bench/evaluation/tests-$configuration.txt"
swift test -c "$configuration" --jobs 4 list > "$tests"
suite="$(swift build -c "$configuration" --show-bin-path)/DictatorPackageTests.xctest"
[[ -d "$suite" ]] || { echo "Missing compiled test bundle." >&2; exit 1; }
runner=$(xcrun --find xctest)
verify_group() {
    local label="$1" filter="$2" log=".bench/evaluation/learning-$1.log" selected
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
        "$runner" -XCTest "$filter" "$suite" 2>&1 | tee "$log"
    if grep -Eq 'skipped|[Ee]xecuted 0 tests' "$log"; then
        echo "Incomplete $label checks." >&2
        exit 1
    fi
    for selected in ${filter//,/ }; do
        selected=${selected%/*}
        grep -Fq "Test Suite '${selected##*.}' passed" "$log" ||
            { echo "Missing or failed suite $selected." >&2; exit 1; }
    done
}
verify_group core 'DictatorCoreTests.AutonomousReviewTests,DictatorCoreTests.EditLearningTests,DictatorCoreTests.LearningAuditTests,DictatorCoreTests.FieldIntentTests,DictatorCoreTests.WebEditorTests,DictatorCoreTests.JournalTests'
verify_group pipeline 'DictatorTests.ImprovementCenterTests,DictatorTests.PersonalizationTests,DictatorTests.PipelineTests,DictatorTests.RecoveryTests'
verify_group spelling 'DictatorTests.SpellingInferenceTests'
verify_group speech 'DictatorTests.RecognitionIntegrationTests,DictatorTests.SpeechReplayTests'
if [[ $# == 2 ]]; then
    # Explicit suites only. Do not execute microphone, desktop layout, or
    # pasteboard tests. The lifecycle suite uses only injected input fakes.
    verify_group audio 'DictatorCoreTests.AudioBufferTests,DictatorCoreTests.MicrophoneLifecycleTests,DictatorCoreTests.NativeInputTests,DictatorCoreTests.HotkeysTests'
    verify_group writing 'DictatorCoreTests.CleanupTests,DictatorCoreTests.CleanupCommandTests,DictatorCoreTests.ContextualLayoutTests,DictatorCoreTests.EmailLayoutTests,DictatorCoreTests.EverydayTests,DictatorCoreTests.FieldContextTests,DictatorCoreTests.StyleInstructionTests,DictatorCoreTests.WritingCorpusTests,DictatorCoreTests.WritingTests'
    verify_group history 'DictatorCoreTests.HistoryExpansionTests,DictatorTests.RuntimeStatusTests'
    # Mixed suites need a positive list of the individual pure methods.
    methods=$(grep -E '^DictatorCoreTests\.(InsertionTests|SpokenEditTests)/test[[:alnum:]_]+$' "$tests" |
        grep -Ev 'Clipboard|testFocusLoss' | sort -u)
    [[ $(echo "$methods" | wc -l) -eq 22 ]] ||
        { echo "Review the mixed suites before running any new interaction tests." >&2; exit 1; }
    verify_group boundaries "$(echo "$methods" | paste -sd, -)"
    [[ $(grep -c "Test Case .* passed (" .bench/evaluation/learning-boundaries.log) == 22 ]] ||
        { echo "Missing boundary tests." >&2; exit 1; }
    count=$(grep -h "Test Case .* passed (" .bench/evaluation/learning-{core,pipeline,spelling,speech,audio,writing,history,boundaries}.log | wc -l)
    echo "Noninteractive $configuration tests passed $count"
fi
echo "Passed offline learning, speech, and spelling checks."
