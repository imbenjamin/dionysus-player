"""Tests for run-test-plan.sh, the build-and-test action's "Test" step.

Each test runs the script with fake `xcodebuild`, `xcrun` and `xcbeautify`
first on PATH (and a fake Duo pose script), so it runs anywhere bash and
python3 do, ubuntu-latest included. The fake xcodebuild plays one outcome per
invocation from FAKE_OUTCOMES: `pass`, `infra` (the runner's early exit, on
stderr, as xcodebuild prints it) or `test` (a failed test case). The fake
xcrun answers `xcresulttool get` with FAKE_RESULTS, a fixture's JSON, so a
`test` failure can be one the Simulator's shutdown caused.

What they pin is the plan's first review point: an infrastructure failure
gets exactly one rerun on a rebooted Simulator, so a genuine launch-crash
regression fails after that one rerun and never loops, and an ordinary test
failure is never rerun at this level.

Run with `python3 -m unittest discover -s Scripts/ci -v`.
"""

import os
import shutil
import subprocess
import tempfile
import textwrap
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "run-test-plan.sh")
SIGNATURE = "Early unexpected exit, operation never finished bootstrapping"
WARNING = (
    f"::warning::Infrastructure failure ({SIGNATURE}); "
    "rebooting the simulator and running the plan once more"
)

FAKE_XCODEBUILD = textwrap.dedent(
    r"""
    #!/bin/bash
    echo "$*" >> "$FAKE_DIR/xcodebuild.calls"
    echo "xcodebuild $*" >> "$FAKE_DIR/all.calls"
    n=$(wc -l < "$FAKE_DIR/xcodebuild.calls" | tr -d ' ')
    read -r -a outcomes <<< "$FAKE_OUTCOMES"
    outcome=${outcomes[$((n - 1))]:-missing}
    echo "Test Suite 'Selected tests' started at 2026-11-03 10:00:00.000."
    case "$outcome" in
      pass)
        echo "Test Case '-[DionysusPlayerUITests.SmokeJourneyTests testA]' passed (1.000 seconds)."
        exit 0 ;;
      infra)
        printf 'Testing failed:\n\tDionysusPlayerUITests-Runner (42740) encountered an error (%s - no restart will be attempted. (Underlying Error: The test runner crashed while preparing to run tests: DionysusPlayerUITests-Runner at -[XCTWaiter(StallHandling) handleStalledWait:]))\n\n** TEST EXECUTE FAILED **\n' \
          "Early unexpected exit, operation never finished bootstrapping" >&2
        exit 65 ;;
      lost)
        printf 'Testing failed:\n\tThe operation couldn\xe2\x80\x99t be completed. (Mach error -308 - (ipc/mig) server died)\n\tUnable to boot device because we cannot determine the runtime bundle.\n\nFailing tests:\n\tLaunchJourneyTests.test_firstLaunch_showsWelcome_thenGetStartedFindsServers()\n\n** TEST EXECUTE FAILED **\n' >&2
        exit 65 ;;
      test)
        echo "Test Case '-[DionysusPlayerUITests.SmokeJourneyTests testA]' failed (1.000 seconds)."
        printf 'Failing tests:\n\tSmokeJourneyTests.testA()\n\n** TEST EXECUTE FAILED **\n' >&2
        exit 65 ;;
      *)
        echo "fake xcodebuild: no outcome for invocation $n" >&2
        exit 99 ;;
    esac
    """
).lstrip()

FAKE_XCRUN = textwrap.dedent(
    r"""
    #!/bin/bash
    echo "xcrun $*" >> "$FAKE_DIR/all.calls"
    if [ "$1 $2" = "xcresulttool get" ]; then
      [ -n "$FAKE_RESULTS" ] && cat "$FAKE_RESULTS"
      exit 0
    fi
    # FAKE_BOOTSTATUS_FAILS: how many bootstatus calls fail before one works.
    if [ "$1 $2" = "simctl bootstatus" ]; then
      echo x >> "$FAKE_DIR/bootstatus.calls"
      if [ "$(wc -l < "$FAKE_DIR/bootstatus.calls")" -le "${FAKE_BOOTSTATUS_FAILS:-0}" ]; then
        echo "fake bootstatus: failed" >&2
        exit 1
      fi
    fi
    exit 0
    """
).lstrip()

# The boot retry's pause, skipped.
FAKE_SLEEP = "#!/bin/bash\nexit 0\n"

# Marks what passed through it, so a test can tell stdout (piped through
# xcbeautify) from stderr (printed as it is).
FAKE_XCBEAUTIFY = textwrap.dedent(
    r"""
    #!/bin/bash
    while IFS= read -r line; do echo "xcbeautify| $line"; done
    """
).lstrip()

FAKE_POSE = textwrap.dedent(
    r"""
    #!/bin/bash
    echo "pose $*" >> "$FAKE_DIR/all.calls"
    exit "${FAKE_POSE_STATUS:-0}"
    """
).lstrip()


class RunTestPlanTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="run-test-plan-")
        self.addCleanup(shutil.rmtree, self.dir)
        self.bin = os.path.join(self.dir, "bin")
        os.mkdir(self.bin)
        for name, body in (
            ("xcodebuild", FAKE_XCODEBUILD),
            ("xcrun", FAKE_XCRUN),
            ("xcbeautify", FAKE_XCBEAUTIFY),
            ("sleep", FAKE_SLEEP),
        ):
            self.write_executable(os.path.join(self.bin, name), body)
        self.pose = os.path.join(self.dir, "set-duo-pose.sh")
        self.write_executable(self.pose, FAKE_POSE)
        self.logs = os.path.join(self.dir, "logs")

    def write_executable(self, path, body):
        with open(path, "w") as f:
            f.write(body)
        os.chmod(path, 0o755)

    def run_script(self, outcomes, **env):
        environment = {
            "PATH": self.bin + os.pathsep + os.environ["PATH"],
            "FAKE_DIR": self.dir,
            "FAKE_OUTCOMES": outcomes,
            "SCHEME": "DionysusPlayer",
            "PROJECT": "DionysusPlayer.xcodeproj",
            "TEST_PLAN": "UITests-Smoke",
            "PLATFORM": "iOS",
            "UDID": "4B0BE77E-AB8A-41A1-8820-8A2922D761E0",
            "RESULT_BUNDLE_PATH": ".build/UITestResults.xcresult",
            "RETRY_TESTS_ON_FAILURE": "false",
            "RUN_TESTS_UNTIL_FAILURE": "false",
            "TEST_ITERATIONS": "",
            "ONLY_TESTING": "",
            "DUO_POSE": "",
            "CODE_COVERAGE": "false",
            "LOG_DIR": self.logs,
            "DUO_POSE_SCRIPT": self.pose,
        }
        environment.update(env)
        return subprocess.run(
            ["bash", SCRIPT],
            env=environment,
            cwd=self.dir,
            capture_output=True,
            text=True,
            timeout=60,
        )

    def xcodebuild_calls(self):
        path = os.path.join(self.dir, "xcodebuild.calls")
        if not os.path.exists(path):
            return []
        with open(path) as f:
            return f.read().splitlines()

    def all_calls(self):
        path = os.path.join(self.dir, "all.calls")
        if not os.path.exists(path):
            return []
        with open(path) as f:
            return f.read().splitlines()

    def simctl_calls(self):
        return [c for c in self.all_calls() if c.startswith("xcrun simctl")]

    # (a)
    def test_infrastructureThenPass_rerunsOnceAfterARebootAndPasses(self):
        result = self.run_script("infra pass")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = self.xcodebuild_calls()
        self.assertEqual(len(calls), 2)
        self.assertIn("-resultBundlePath .build/UITestResults.xcresult", calls[0])
        self.assertIn("-resultBundlePath .build/UITestResults-attempt-2.xcresult", calls[1])
        self.assertIn(WARNING, result.stdout.splitlines())
        udid = "4B0BE77E-AB8A-41A1-8820-8A2922D761E0"
        self.assertEqual(
            self.simctl_calls(),
            [
                f"xcrun simctl shutdown {udid}",
                f"xcrun simctl boot {udid}",
                f"xcrun simctl bootstatus {udid} -b",
            ],
        )
        # The reboot comes between the two attempts.
        everything = self.all_calls()
        self.assertTrue(everything[0].startswith("xcodebuild "))
        self.assertTrue(everything[-1].startswith("xcodebuild "))

    # (b)
    def test_infrastructureTwice_failsAfterOneRerunAndNeverRunsAThird(self):
        result = self.run_script("infra infra pass")
        self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 2)
        self.assertEqual(result.stdout.count("::warning::Infrastructure failure"), 1)
        self.assertIn("::error::", result.stdout + result.stderr)

    # (c)
    def test_testFailure_failsWithoutARerunOrAReboot(self):
        result = self.run_script("test pass")
        self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 1)
        self.assertEqual(self.simctl_calls(), [])
        self.assertNotIn("::warning::", result.stdout + result.stderr)

    # (d)
    def test_pass_runsOnce(self):
        result = self.run_script("pass pass")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 1)
        self.assertEqual(self.simctl_calls(), [])
        self.assertNotIn("::warning::", result.stdout + result.stderr)

    # (e)
    def test_duoPose_isSetAgainAfterTheRebootAndBeforeTheRerun(self):
        result = self.run_script("infra pass", DUO_POSE="book")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        everything = self.all_calls()
        pose = everything.index(
            "pose 4B0BE77E-AB8A-41A1-8820-8A2922D761E0 book"
        )
        bootstatus = next(i for i, c in enumerate(everything) if "simctl bootstatus" in c)
        second_run = max(i for i, c in enumerate(everything) if c.startswith("xcodebuild "))
        self.assertLess(bootstatus, pose)
        self.assertLess(pose, second_run)

    def test_withoutADuoPose_thePoseScriptIsNotRun(self):
        self.run_script("infra pass")
        self.assertFalse(any(c.startswith("pose ") for c in self.all_calls()))

    def test_aPoseThatDoesNotTake_failsWithoutTheRerun(self):
        result = self.run_script("infra pass", DUO_POSE="book", FAKE_POSE_STATUS="1")
        self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 1)

    def test_aSimulatorThatDoesNotComeBack_failsWithoutTheRerun(self):
        result = self.run_script("infra pass", FAKE_BOOTSTATUS_FAILS="2")
        self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 1)

    def test_aBootThatFailsOnce_isRetriedAfterListingTheRuntimes(self):
        # As the action's boot step: listing them makes CoreSimulator find a
        # runtime it had lost (#515).
        result = self.run_script("infra pass", FAKE_BOOTSTATUS_FAILS="1")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 2)
        udid = "4B0BE77E-AB8A-41A1-8820-8A2922D761E0"
        self.assertEqual(self.simctl_calls()[2:], [
            f"xcrun simctl bootstatus {udid} -b",
            f"xcrun simctl shutdown {udid}",
            "xcrun simctl list runtimes",
            f"xcrun simctl bootstatus {udid} -b",
        ])

    def test_diagnosticsAreNeverCollected(self):
        self.run_script("infra pass")
        for call in self.xcodebuild_calls():
            self.assertIn("-collect-test-diagnostics never", call)

    def test_theInputsReachXcodebuild(self):
        self.run_script(
            "pass",
            RETRY_TESTS_ON_FAILURE="true",
            TEST_ITERATIONS="5",
            ONLY_TESTING="T/A T/B/test_c",
        )
        (call,) = self.xcodebuild_calls()
        self.assertTrue(call.startswith("test-without-building "))
        for expected in (
            "-scheme DionysusPlayer",
            "-project DionysusPlayer.xcodeproj",
            "-testPlan UITests-Smoke",
            "-destination platform=iOS Simulator,id=4B0BE77E-AB8A-41A1-8820-8A2922D761E0",
            "-retry-tests-on-failure -test-iterations 5",
            "-only-testing:T/A -only-testing:T/B/test_c",
        ):
            self.assertIn(expected, call)

    def test_noRetryFlagsUnlessAskedFor(self):
        self.run_script("pass", TEST_ITERATIONS="5")
        (call,) = self.xcodebuild_calls()
        self.assertNotIn("-retry-tests-on-failure", call)
        self.assertNotIn("-test-iterations", call)
        self.assertNotIn("-only-testing", call)

    def test_runUntilFailure_passesItsFlagAndTheIterationCount(self):
        self.run_script("pass", RUN_TESTS_UNTIL_FAILURE="true", TEST_ITERATIONS="5")
        (call,) = self.xcodebuild_calls()
        self.assertIn("-run-tests-until-failure -test-iterations 5", call)
        self.assertNotIn("-retry-tests-on-failure", call)

    def test_runUntilFailureWithoutIterations_leavesTheDefault(self):
        self.run_script("pass", RUN_TESTS_UNTIL_FAILURE="true")
        (call,) = self.xcodebuild_calls()
        self.assertIn("-run-tests-until-failure", call)
        self.assertNotIn("-test-iterations", call)

    def test_bothRepeatModes_isAnErrorAndRunsNothing(self):
        result = self.run_script(
            "pass", RUN_TESTS_UNTIL_FAILURE="true", RETRY_TESTS_ON_FAILURE="true"
        )
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertEqual(self.xcodebuild_calls(), [])

    def test_noUntilFailureFlagUnlessAskedFor(self):
        self.run_script("pass", TEST_ITERATIONS="5")
        (call,) = self.xcodebuild_calls()
        self.assertNotIn("-run-tests-until-failure", call)

    def test_codeCoverage_passesItsFlag(self):
        self.run_script("pass", CODE_COVERAGE="true")
        (call,) = self.xcodebuild_calls()
        self.assertIn("-enableCodeCoverage YES", call)

    def test_noCoverageFlagUnlessAskedFor(self):
        self.run_script("pass")
        (call,) = self.xcodebuild_calls()
        self.assertNotIn("-enableCodeCoverage", call)

    def test_stdoutGoesThroughXcbeautify_stderrDoesNot_andTheLogKeepsBoth(self):
        result = self.run_script("infra pass")
        self.assertIn("xcbeautify| Test Suite 'Selected tests' started", result.stdout)
        self.assertIn("Testing failed:", result.stderr)
        self.assertNotIn("xcbeautify| Testing failed:", result.stdout)
        with open(os.path.join(self.logs, "test-attempt-1.log")) as f:
            first = f.read()
        self.assertIn("Test Suite 'Selected tests' started", first)
        self.assertIn(SIGNATURE, first)
        self.assertTrue(os.path.exists(os.path.join(self.logs, "test-attempt-2.log")))

    def test_stderrLogStartsOnALineOfItsOwn(self):
        self.run_script("infra pass")
        with open(os.path.join(self.logs, "test-attempt-1.log")) as f:
            lines = f.read().splitlines()
        self.assertIn("Testing failed:", lines)

    def test_noRerun_leavesNoMarker(self):
        self.run_script("pass")
        self.assertFalse(os.path.exists(os.path.join(self.logs, "test-rerun.txt")))

    def test_rerun_leavesAMarkerNamingTheSignature(self):
        marker = os.path.join(self.logs, "test-rerun.txt")
        self.run_script("infra pass")
        with open(marker) as f:
            self.assertEqual(f.read().strip(), SIGNATURE)


    # The Simulator shutting down mid-plan (tvOS 27.0, image of 2026-11-04).
    SHUTDOWN = os.path.join(HERE, "fixtures", "test-results-simulator-shutdown.json")
    CRASHED = ("DionysusTVUITests/PlayerPanelJourneyTests/"
               "test_audio_selectMovesTheTick_andTheChoiceIsRememberedNextTime")

    def test_aTestKilledByTheShutdown_isRerunAloneOnTheSameSimulator_andPasses(self):
        result = self.run_script("test pass", FAKE_RESULTS=self.SHUTDOWN,
                                 RETRY_TESTS_ON_FAILURE="true", TEST_ITERATIONS="5",
                                 ONLY_TESTING="DionysusTVUITests/A DionysusTVUITests/B")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        first, second = self.xcodebuild_calls()
        self.assertIn("-only-testing:DionysusTVUITests/A -only-testing:DionysusTVUITests/B", first)
        self.assertIn(f"-only-testing:{self.CRASHED} -resultBundlePath "
                      ".build/UITestResults-attempt-2.xcresult", second)
        self.assertNotIn("-only-testing:DionysusTVUITests/A", second)
        self.assertIn("-retry-tests-on-failure -test-iterations 5", second)
        self.assertIn("::warning::The Simulator shut down mid-test or a test hung past its time "
                      f"allowance, losing {self.CRASHED}; running only those once more", result.stdout)
        # No reboot: xcodebuild already brought it back; only checked booted.
        self.assertEqual([c for c in self.simctl_calls() if "bootstatus" not in c], [])
        with open(os.path.join(self.logs, "test-crash-rerun.txt")) as f:
            self.assertEqual(f.read().splitlines(), [self.CRASHED])
        self.assertFalse(os.path.exists(os.path.join(self.logs, "test-rerun.txt")))

    def test_aTestPastItsTimeAllowance_isRerunAlone_andPasses(self):
        # The nightly of 2026-11-29 (iPhone, iOS 27.2): the launch hung, and
        # xcodebuild ran none of the test's retries after the timeout.
        hung = ("DionysusPlayerUITests/AuthJourneyTests/"
                "testAcceptingTheHTTPFallbackForAnUnverifiableServerReachesLogin")
        result = self.run_script(
            "test pass", RETRY_TESTS_ON_FAILURE="true", TEST_ITERATIONS="3",
            FAKE_RESULTS=os.path.join(HERE, "fixtures", "test-results-time-allowance.json"))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        _, second = self.xcodebuild_calls()
        self.assertIn(f"-only-testing:{hung} -resultBundlePath", second)
        self.assertIn("a test hung past its time allowance, losing", result.stdout)

    def test_aKilledTestThatFailsWhenRerun_failsWithoutAThirdRun(self):
        result = self.run_script("test test pass", FAKE_RESULTS=self.SHUTDOWN)
        self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 2)
        self.assertIn("::error::", result.stdout + result.stderr)

    def test_aRealFailure_isNotRerunWhateverTheBundle(self):
        result = self.run_script(
            "test pass", FAKE_RESULTS=os.path.join(HERE, "fixtures", "test-results-failing.json"))
        self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 1)
        self.assertFalse(os.path.exists(os.path.join(self.logs, "test-crash-rerun.txt")))

    def test_aSimulatorThatIsNotBootedForTheCrashRerun_failsWithoutIt(self):
        result = self.run_script("test pass", FAKE_RESULTS=self.SHUTDOWN, FAKE_BOOTSTATUS_FAILS="2")
        self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 1)

    # The runtime gone mid-plan (#515; nightly 46618382878, tvOS 26.5):
    # xcodebuild stopped after the lost test, so the rest never ran.
    RUNTIME_LOST = os.path.join(HERE, "fixtures", "test-results-runtime-lost.json")
    LOST_SIGNATURE = "Unable to boot device because we cannot determine the runtime bundle"

    def test_testsLostWithTheRuntime_rerunTheWholePlanOnARebootedSimulator(self):
        result = self.run_script("lost pass", FAKE_RESULTS=self.RUNTIME_LOST,
                                 ONLY_TESTING="DionysusTVUITests/A")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        first, second = self.xcodebuild_calls()
        # The plan's own selection, not just the lost test.
        self.assertIn("-only-testing:DionysusTVUITests/A -resultBundlePath "
                      ".build/UITestResults-attempt-2.xcresult", second)
        self.assertNotIn("LaunchJourneyTests", second)
        self.assertIn(f"::warning::Infrastructure failure ({self.LOST_SIGNATURE}); "
                      "rebooting the simulator and running the plan once more", result.stdout)
        self.assertIn("xcrun simctl shutdown 4B0BE77E-AB8A-41A1-8820-8A2922D761E0",
                      self.simctl_calls())
        with open(os.path.join(self.logs, "test-rerun.txt")) as f:
            self.assertEqual(f.read().strip(), self.LOST_SIGNATURE)
        self.assertFalse(os.path.exists(os.path.join(self.logs, "test-crash-rerun.txt")))

    def test_testsLostWithTheRuntime_thatFailAgain_failWithoutAThirdRun(self):
        result = self.run_script("lost lost pass", FAKE_RESULTS=self.RUNTIME_LOST)
        self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 2)

    def test_aRealFailure_beforeTheRuntimeWent_isNotRerun(self):
        # Nightly of 2026-11-28: an assertion failed, then the runtime went.
        result = self.run_script(
            "lost pass", FAKE_RESULTS=os.path.join(HERE, "fixtures", "test-results-failing.json"))
        self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
        self.assertEqual(len(self.xcodebuild_calls()), 1)
        self.assertEqual(self.simctl_calls(), [])

if __name__ == "__main__":
    unittest.main()
