#!/bin/bash
# Runs one test plan on an already-built app: the build-and-test action's
# "Test" step, kept here so Scripts/ci/test_run_test_plan.py can run it
# against fake tools.
#
# If the test runner dies before running a test (xcodebuild_failure.py's
# signatures: a Simulator fault no test-level retry reaches), it reboots the
# Simulator, sets the Duo's pose again if there is one, and runs the plan
# once more, with a `::warning::` naming the signature. Never a third time:
# a genuine crash at launch reads the same as a runner fault, and must fail.
# Any other failure, and a second failure, exits with xcodebuild's status.
#
# If the plan ran and its only failures are tests killed by the Simulator
# shutting down mid-test ("Test crashed with signal term."; tvOS 27.0 since
# the image of 2026-11-04) or past the plan's time allowance ("Test exceeded
# execution time allowance"), which crashed_tests.py picks out of the result
# bundle and which xcodebuild's retry never reaches, it runs just those tests
# once more on the same Simulator,
# with a `::warning::` naming them, and leaves their names in
# test-crash-rerun.txt for the summary. Any other failure among them, or one
# in the rerun, fails the step.
#
# If those tests were lost because the Simulator's runtime went mid-plan
# (#515: "Unable to boot device because we cannot determine the runtime
# bundle", "Unable to locate launchd_sim"), xcodebuild stopped there and the
# tests after them never ran, so the whole plan runs again on a rebooted
# Simulator, as for a runner that died before any test.
#
# Before either rerun, a Simulator that won't boot is shut down and tried once
# more after listing the runtimes, which makes CoreSimulator look for a lost
# one again (the action's "Wait for the simulator" step does the same).
#
# Diagnostics collection is off: on a failure xcodebuild otherwise spends up
# to 10 minutes collecting a sysdiagnose from the Simulator, which nobody
# reads (TESTING.md, "Where they run in CI").
#
# Inputs, from the environment (the action's inputs of the same names):
#   SCHEME, PROJECT, TEST_PLAN, PLATFORM ("iOS" or "tvOS"), UDID,
#   RESULT_BUNDLE_PATH (attempt 2 writes "<name>-attempt-2.xcresult" beside
#   it), RETRY_TESTS_ON_FAILURE ("true"/"false"), RUN_TESTS_UNTIL_FAILURE
#   ("true"/"false"; xcodebuild refuses it together with the retry flag, so
#   both set is an error), TEST_ITERATIONS,
#   ONLY_TESTING (space-separated), DUO_POSE (empty, or a pose for
#   Scripts/duo-pose/set-duo-pose.sh), CODE_COVERAGE ("true"/"false"; the
#   build must have been made with coverage on too).
# For the tests: LOG_DIR (default .build) and DUO_POSE_SCRIPT.
#
# Runs on macOS's /bin/bash 3.2: no `set -u` (an empty array is "unbound"
# there) and no waiting on process substitutions.
set -eo pipefail

for name in SCHEME PROJECT TEST_PLAN PLATFORM UDID RESULT_BUNDLE_PATH; do
  if [ -z "${!name}" ]; then
    echo "::error::run-test-plan.sh: $name is not set." >&2
    exit 2
  fi
done

if [ "$RETRY_TESTS_ON_FAILURE" = "true" ] && [ "$RUN_TESTS_UNTIL_FAILURE" = "true" ]; then
  echo "::error::run-test-plan.sh: RETRY_TESTS_ON_FAILURE and RUN_TESTS_UNTIL_FAILURE can't both be true." >&2
  exit 2
fi

here=$(cd "$(dirname "$0")" && pwd)
log_dir=${LOG_DIR:-.build}
pose_script=${DUO_POSE_SCRIPT:-$here/../duo-pose/set-duo-pose.sh}
mkdir -p "$log_dir"

args=(
  -scheme "$SCHEME"
  -project "$PROJECT"
  -testPlan "$TEST_PLAN"
  -destination "platform=$PLATFORM Simulator,id=$UDID"
  -collect-test-diagnostics never
  # The directory setup-ios-project caches; the build used it too, so this
  # run doesn't resolve the packages again.
  -clonedSourcePackagesDirPath .build/SourcePackages
)
if [ "$RETRY_TESTS_ON_FAILURE" = "true" ]; then
  args+=(-retry-tests-on-failure)
  if [ -n "$TEST_ITERATIONS" ]; then
    args+=(-test-iterations "$TEST_ITERATIONS")
  fi
fi
if [ "$RUN_TESTS_UNTIL_FAILURE" = "true" ]; then
  args+=(-run-tests-until-failure)
  if [ -n "$TEST_ITERATIONS" ]; then
    args+=(-test-iterations "$TEST_ITERATIONS")
  fi
fi
if [ "$CODE_COVERAGE" = "true" ]; then
  args+=(-enableCodeCoverage YES)
fi
# The plan's own selection; the crash rerun replaces it.
plan_args=("${args[@]}")
# Word-split on purpose: one identifier per word.
# shellcheck disable=SC2086
for test in $ONLY_TESTING; do
  plan_args+=("-only-testing:$test")
done

# run_attempt <n> <result bundle> [tests]: tests, space-separated, replace
# the plan's selection. xcodebuild's stdout goes through xcbeautify
# as before, and its stderr (where "Testing failed:" and the runner's error
# go, which xcbeautify would drop) straight to the job log as before. Both are
# also kept, raw, in $log_dir/test-attempt-<n>.log for the classifier: stdout
# first, then stderr. The descriptor swap keeps both pipelines ones bash
# waits for, and pipefail carries xcodebuild's status out of each.
run_attempt() {
  local -a run_args=("${plan_args[@]}")
  if [ -n "$3" ]; then run_args=("${args[@]}"); fi
  local test
  for test in $3; do run_args+=("-only-testing:$test"); done
  local log="$log_dir/test-attempt-$1.log"
  local err="$log_dir/test-attempt-$1.stderr.log"
  local status=0
  { xcodebuild test-without-building "${run_args[@]}" -resultBundlePath "$2" \
      2>&1 1>&3 3>&- | tee "$err" 3>&- >&2; } 3>&1 \
    | tee "$log" | xcbeautify --renderer github-actions || status=$?
  # A newline first: stdout may end mid-line, which would glue the stderr
  # log's first line onto it.
  echo >> "$log"
  cat "$err" >> "$log"
  return "$status"
}

classify() {
  python3 "$here/xcodebuild_failure.py" "$log_dir/test-attempt-$1.log" || echo test
}

# Polls instead of `timeout`, which macOS lacks.
boot_status() {
  local limit=600 start=$SECONDS out="$log_dir/bootstatus.log" pid
  xcrun simctl bootstatus "$UDID" -b > "$out" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ $((SECONDS - start)) -ge "$limit" ]; then
      kill "$pid" 2>/dev/null || true
      tail -n 20 "$out"
      return 1
    fi
    sleep 2
  done
  if ! wait "$pid"; then
    tail -n 20 "$out"
    return 1
  fi
}

wait_for_boot() {
  boot_status && return 0
  echo "::warning::'simctl bootstatus' failed for $UDID; listing the runtimes and trying once more."
  xcrun simctl shutdown "$UDID" 2>/dev/null || true
  xcrun simctl list runtimes
  sleep 10
  boot_status
}

# Tests lost to the Simulator shutting down mid-plan or to a hang, or nothing if the
# bundle shows any other failure (crashed_tests.py).
crashed_tests() {
  local json="$log_dir/test-results-attempt-1.json"
  xcrun xcresulttool get test-results tests --path "$RESULT_BUNDLE_PATH" > "$json" 2>/dev/null || return 0
  python3 "$here/crashed_tests.py" "$json" | tr '\n' ' ' | sed 's/ *$//'
}

# Leftover markers from an earlier run must not claim a rerun that didn't happen.
rm -f "$log_dir/test-rerun.txt" "$log_dir/test-crash-rerun.txt"
status=0
run_attempt 1 "$RESULT_BUNDLE_PATH" || status=$?
if [ "$status" -eq 0 ]; then
  exit 0
fi

classification=$(classify 1)
if [ "${classification%%:*}" != infrastructure ]; then
  crashed=$(crashed_tests) || crashed=""
  lost_runtime=$(grep -oE -m1 "Unable to boot device because we cannot determine the runtime bundle|Unable to locate launchd_sim" \
    "$log_dir/test-attempt-1.log" | head -n1) || lost_runtime=""
  if [ -n "$crashed" ] && [ -n "$lost_runtime" ]; then
    classification="infrastructure:$lost_runtime"
  fi
fi
case "$classification" in
  infrastructure:*) signature=${classification#infrastructure:} ;;
  *)
    if [ -z "$crashed" ]; then
      echo "The plan failed (xcodebuild exit $status) after running tests; not rerunning it."
      exit "$status"
    fi
    # Read by the action's "Summarize results" step, one per line.
    echo "$crashed" | tr ' ' '\n' > "$log_dir/test-crash-rerun.txt"
    echo "::warning::The Simulator shut down mid-test or a test hung past its time allowance, losing $crashed; running only those once more"
    if ! wait_for_boot; then
      echo "::error::The simulator ($UDID) wasn't booted for the rerun, so the crashed tests weren't run again." >&2
      exit "$status"
    fi
    status=0
    run_attempt 2 "${RESULT_BUNDLE_PATH%.xcresult}-attempt-2.xcresult" "$crashed" || status=$?
    if [ "$status" -ne 0 ]; then
      echo "::error::The tests lost to the Simulator's shutdown or a hang failed again when rerun (xcodebuild exit $status)."
    fi
    exit "$status"
    ;;
esac

echo "$signature" > "$log_dir/test-rerun.txt" # read by xcresult_summary.py's step
echo "::warning::Infrastructure failure ($signature); rebooting the simulator and running the plan once more"
xcrun simctl shutdown "$UDID" || true
if ! xcrun simctl boot "$UDID"; then
  echo "'simctl boot' failed; 'simctl bootstatus -b' boots it instead."
fi
if ! wait_for_boot; then
  echo "::error::The simulator ($UDID) didn't come back after the reboot, so the plan wasn't rerun." >&2
  exit "$status"
fi
if [ -n "$DUO_POSE" ]; then
  if ! "$pose_script" "$UDID" "$DUO_POSE"; then
    echo "::error::The iPhone Duo's $DUO_POSE pose didn't take after the reboot, so the plan wasn't rerun." >&2
    exit "$status"
  fi
fi

status=0
run_attempt 2 "${RESULT_BUNDLE_PATH%.xcresult}-attempt-2.xcresult" || status=$?
if [ "$status" -ne 0 ]; then
  echo "::error::The plan failed again on the rebooted simulator (xcodebuild exit $status, $(classify 2)); it isn't run a third time."
fi
exit "$status"
