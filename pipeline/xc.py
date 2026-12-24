#!/usr/bin/env python3
"""Build, test and run Piru from any checkout, reusing one warm build.

    pipeline/xc.py test                       # full suite, on this Mac
    pipeline/xc.py test -only DoseEntryTests  # one suite (repeatable), or Suite/testName
    pipeline/xc.py test --ios                 # on the simulator: Live Activity, watch, UIKit
    pipeline/xc.py build [--ios]              # compile only
    pipeline/xc.py run [-- app arguments]     # open the Mac app on its own empty journal

How it stays fast:

- **One build path for every worktree.** Swift's incremental state is keyed on absolute
  paths, so a worktree built where it lies starts from nothing. Each run copies the files
  that differ from the last run into one mirror and builds there: switching worktrees
  recompiles what differs between them.
- **One build at a time.** Three concurrent builds of this app each take about four times
  as long as one alone. A run waits for the lock, and says whose it is waiting for.
- **Several test hosts at once.** The tests share one main thread per process, so the full Mac
  suite is split over clones of the app, each with its own identifier and sandbox: one per two
  cores, up to five.
- **No compilation cache.** A Swift compile's cache key covers every source file in the
  module, and the app is one module, so any edit misses for all of it.

Everything it writes goes under ~/Library/Caches/piru-xc. To keep build output on another disk,
run `git config piru.buildRoot <folder>` once per clone, or set PIRU_BUILD_ROOT. The source
mirror and the apps it launches stay in the caches folder either way.

The Mac app here has its own bundle identifier and always runs in the App Sandbox. The app
clears files in its Documents and Library folders, and without a sandbox those are the
user's own; `verify_sandboxed` refuses to launch such a build.
"""

from __future__ import annotations

import argparse
import contextlib
import fcntl
import json
import os
import platform
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from local_paths import REPO, build_root

CACHES = Path.home() / "Library/Caches/piru-xc"
BUILD_ROOT = build_root()
ROOT = BUILD_ROOT / "xc" if BUILD_ROOT else CACHES
# Never under the build root, which may be an external disk: a test host may read every path, and
# macOS asks a person before such an app reads a removable volume, its own folder and the sources
# its tests open included. An ad hoc signature differs on every build, so no answer is remembered.
MIRROR = CACHES / "src"
STAGED = CACHES / "products"
HOSTS = CACHES / "hosts"
DERIVED_DATA = ROOT / "DerivedData"
PACKAGES = ROOT / "SourcePackages"
LOGS = ROOT / "logs"
LOCK = ROOT / "lock"
DURATIONS = ROOT / "durations.json"

# What the project compiles, bundles, or reads from a test.
MIRRORED = [
    "Piru",
    "Piru.xcodeproj",
    "PiruComplication",
    "PiruLiveActivityExtension",
    "PiruTests",
    "PiruWatch Watch App",
    "PiruWidget",
    "Shared",
    "StoreKit",
    "data/curated",
]
DATABASE = "Piru/Data/piru-substances.sqlite"
# Written by Xcode into the mirror; deleting it makes every build resolve the packages again.
PACKAGE_PINS = "Piru.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

BUNDLE_ID = "glass.kagerou.piru.dev"
HOST_COUNT = int(os.environ.get("PIRU_TEST_HOSTS") or max(1, min(5, (os.cpu_count() or 2) // 2)))
SIMULATOR = os.environ.get("SIM_NAME")
PREFERRED_SIMULATOR = "iPhone 18 Pro Max"

STARTUP_TIMEOUT = int(os.environ.get("STARTUP_TIMEOUT", "60"))
RUN_TIMEOUT = int(os.environ.get("RUN_TIMEOUT", "600"))
TEST_TIMEOUT = int(os.environ.get("TEST_TIMEOUT", "60"))

SETTINGS = [
    f"PIRU_BUNDLE_ID={BUNDLE_ID}",
    # Separate from the real legacy group, whose journal a first launch imports.
    f"PIRU_LEGACY_BUNDLE_ID={BUNDLE_ID}.legacy",
    "COMPILATION_CACHE_ENABLE_CACHING=NO",
    "COMPILER_INDEX_STORE_ENABLE=NO",
    "SWIFT_EMIT_LOC_STRINGS=NO",
    # With implicit modules an app edit recompiles the tests that use what changed; with
    # explicit ones it recompiles all of them.
    "SWIFT_ENABLE_EXPLICIT_MODULES=NO",
    "CLANG_ENABLE_CODE_COVERAGE=NO",
    "CLANG_COVERAGE_MAPPING=NO",
]
# Signed to run locally: no profile, so none of the entitlements that need one.
MAC_SETTINGS = [
    "CODE_SIGN_IDENTITY=-",
    "CODE_SIGN_STYLE=Manual",
    "DEVELOPMENT_TEAM=",
    "CODE_SIGN_ENTITLEMENTS=",
    "ENABLE_APP_SANDBOX=YES",
    "ENABLE_HARDENED_RUNTIME=NO",
]

# Swift Testing marks its lines with ✔ and ✘ on the simulator and with SF Symbols on a Mac.
STARTED = re.compile(r"^\S+ Test run started", re.MULTILINE)
COUNT = re.compile(r"^\S+ Test run with (\d+) tests?", re.MULTILINE)
FAILURE = re.compile(
    r"^\S+ (Test .* recorded an issue .*(?:\n(?:↳|\U00100135) .*)*)$", re.MULTILINE
)
DIAGNOSTIC = re.compile(r"^(?:/.*?: )?(?:fatal )?(error|warning): .*$", re.MULTILINE)


def say(message: str) -> None:
    print(f"▸ {message}", flush=True)


# MARK: Lock


@contextlib.contextmanager
def build_lock():
    """Held for a whole run: the build replaces the products the tests execute."""
    ROOT.mkdir(parents=True, exist_ok=True)
    with LOCK.open("a+") as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            handle.seek(0)
            say(f"waiting for {handle.read().strip() or 'another run'}")
            start = time.monotonic()
            fcntl.flock(handle, fcntl.LOCK_EX)
            say(f"waited {time.monotonic() - start:.0f}s")
        handle.seek(0)
        handle.truncate()
        handle.write(f"{REPO.name} (pid {os.getpid()}: {' '.join(sys.argv[1:])})")
        handle.flush()
        yield


# MARK: Mirror


def wanted_files() -> list[str]:
    listed = subprocess.run(
        ["git", "ls-files", "-coz", "--exclude-standard", "--", *MIRRORED],
        cwd=REPO,
        check=True,
        capture_output=True,
        text=True,
    ).stdout.split("\0")
    files = {name for name in listed if name and os.path.lexists(REPO / name)}
    if not (REPO / DATABASE).exists():
        subprocess.run([REPO / "pipeline/fetch-db.sh"], check=True)
    files.add(DATABASE)
    return sorted(files)


def same(source: Path, target: Path) -> bool:
    if source.is_symlink() or target.is_symlink():
        return (
            source.is_symlink()
            and target.is_symlink()
            and os.readlink(source) == os.readlink(target)
        )
    try:
        if source.stat().st_size != target.stat().st_size:
            return False
    except FileNotFoundError:
        return False
    return source.read_bytes() == target.read_bytes()


def sync() -> int:
    """Make the mirror match this checkout, touching only files whose content differs.

    A copied file gets the current time as its modification date, never the source's: the
    build system decides what to recompile from it.
    """
    files = wanted_files()
    changed = 0
    for name in files:
        source, target = REPO / name, MIRROR / name
        if same(source, target):
            continue
        changed += 1
        target.parent.mkdir(parents=True, exist_ok=True)
        target.unlink(missing_ok=True)
        if source.is_symlink():
            target.symlink_to(os.readlink(source))
        else:
            shutil.copyfile(source, target)
    keep = {*files, PACKAGE_PINS}
    for top in MIRRORED:
        for folder, _, names in os.walk(MIRROR / top, topdown=False):
            for name in names:
                path = Path(folder) / name
                if str(path.relative_to(MIRROR)) not in keep:
                    path.unlink()
                    changed += 1
            with contextlib.suppress(OSError):
                os.rmdir(folder)
    return changed


# MARK: Build


def ios_version(runtime: str) -> list[int]:
    """[27, 2] from com.apple.CoreSimulator.SimRuntime.iOS-27-2, which some devices suffix."""
    found = re.search(r"\.iOS-(\d+(?:-\d+)*)", runtime)
    return [int(part) for part in found.group(1).split("-")] if found else []


def simulator_udid() -> str:
    """SIM_NAME's simulator, else the preferred iPhone, else any iPhone on the newest iOS."""
    listed = json.loads(
        subprocess.run(
            ["xcrun", "simctl", "list", "devices", "available", "-j"],
            check=True,
            capture_output=True,
        ).stdout
    )
    phones = [
        (device["name"] == PREFERRED_SIMULATOR, ios_version(runtime), device)
        for runtime, devices in listed["devices"].items()
        if ".iOS-" in runtime
        for device in devices
        if (device["name"] == SIMULATOR if SIMULATOR else device["name"].startswith("iPhone"))
    ]
    if not phones:
        sys.exit(f"✗ No available simulator named {SIMULATOR or 'iPhone …'}.")
    device = max(phones, key=lambda phone: phone[:2])[2]
    say(f"simulator: {device['name']}")
    return device["udid"]


def destination(ios: bool) -> str:
    if ios:
        return f"platform=iOS Simulator,id={simulator_udid()}"
    return f"platform=macOS,arch={platform.machine()}"


def in_checkout(text: str) -> str:
    return text.replace(f"{MIRROR}/", f"{REPO}/")


def build(where: str, ios: bool, action: str) -> None:
    LOGS.mkdir(parents=True, exist_ok=True)
    log = LOGS / f"build-{'ios' if ios else 'mac'}.log"
    start = time.monotonic()
    with log.open("wb") as output:
        status = subprocess.run(
            [
                "xcodebuild",
                action,
                "-project",
                MIRROR / "Piru.xcodeproj",
                "-scheme",
                "Piru",
                "-destination",
                where,
                "-derivedDataPath",
                DERIVED_DATA,
                "-clonedSourcePackagesDirPath",
                PACKAGES,
                "-showBuildTimingSummary",
                *SETTINGS,
                *([] if ios else MAC_SETTINGS),
            ],
            stdout=output,
            stderr=subprocess.STDOUT,
        ).returncode
    text = log.read_text(errors="replace")
    compiled = len(re.findall(r"^SwiftCompile normal \S+ (?!Compiling)", text, re.MULTILINE))
    found = {in_checkout(match.group(0)): match.group(1) for match in DIAGNOSTIC.finditer(text)}
    if status != 0:
        print(
            "\n".join([line for line, kind in found.items() if kind == "error"][:40])
            or text[-3000:]
        )
        sys.exit(f"✗ BUILD FAILED after {time.monotonic() - start:.0f}s. Log: {log}")
    for line in [line for line, kind in found.items() if kind == "warning" and str(REPO) in line][
        :20
    ]:
        print(line)
    say(f"built in {time.monotonic() - start:.0f}s ({compiled} files compiled)")


# MARK: Launching


def mac_products() -> Path:
    """The folder of built Mac products an app is launched from.

    The build's own folder when that is on the caches folder's disk, else a copy of it there,
    brought up to date in place.
    """
    built = DERIVED_DATA / "Build/Products/Debug"
    if built.stat().st_dev == CACHES.stat().st_dev:
        return built
    STAGED.mkdir(parents=True, exist_ok=True)
    subprocess.run(["rsync", "-a", "--delete", f"{built}/", STAGED], check=True)
    return STAGED


def verify_sandboxed(app: Path, identifier: str) -> None:
    raw = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", app], capture_output=True, check=False
    ).stdout
    entitlements = plistlib.loads(raw) if raw else {}
    with (app / "Contents/Info.plist").open("rb") as handle:
        info = plistlib.load(handle)
    if (
        not entitlements.get("com.apple.security.app-sandbox")
        or info["CFBundleIdentifier"] != identifier
    ):
        sys.exit(
            f"✗ {app} is not a sandboxed {identifier}; it could reach the real journal. Not launching it."
        )


# MARK: Test


def newest_xctestrun(ios: bool) -> Path:
    pattern = "*iphonesimulator*.xctestrun" if ios else "*macos*.xctestrun"
    found = sorted(
        (DERIVED_DATA / "Build/Products").glob(pattern), key=lambda path: path.stat().st_mtime
    )
    if not found:
        sys.exit("✗ The build produced no .xctestrun.")
    return found[-1]


def renamed(value, old: str, new: str):
    if isinstance(value, dict):
        return {key: renamed(item, old, new) for key, item in value.items()}
    if isinstance(value, list):
        return [renamed(item, old, new) for item in value]
    return new if value == old else value


def mac_host(index: int, products: Path) -> Path:
    """Clone the built products copy-on-write and return the clone's .xctestrun.

    A clone shares no container or preferences with the others, opens no window and takes no
    focus.
    """
    built = newest_xctestrun(ios=False)
    host = HOSTS / str(index)
    shutil.rmtree(host, ignore_errors=True)
    host.mkdir(parents=True)
    subprocess.run(["cp", "-cR", products, host / "Debug"], check=True)

    identifier = f"{BUNDLE_ID}.host{index}"
    app = host / "Debug/Piru.app"
    info_path = app / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info |= {
        "CFBundleIdentifier": identifier,
        "PiruBundleID": identifier,
        "PiruAppGroup": f"group.{identifier}",
        "LSBackgroundOnly": True,
    }
    info_path.write_bytes(plistlib.dumps(info))
    sign = ["codesign", "--force", "--sign", "-", "--preserve-metadata=entitlements", app]
    subprocess.run(sign, check=True, capture_output=True)
    verify_sandboxed(app, identifier)

    xctestrun = host / built.name
    xctestrun.write_bytes(
        plistlib.dumps(renamed(plistlib.loads(built.read_bytes()), BUNDLE_ID, identifier))
    )
    return xctestrun


def split(durations: dict[str, float], count: int) -> list[list[str]]:
    """Return the test selection for each host, balanced by the last run's durations.

    The first host takes whatever the others do not name, so a suite too new to have a duration
    always runs.
    """
    loads = [0.0] * count
    suites: list[list[str]] = [[] for _ in range(count)]
    for name, seconds in sorted(durations.items(), key=lambda item: -item[1]):
        index = loads.index(min(loads))
        loads[index] += seconds
        suites[index].append(name)
    others = [group for group in suites[1:] if group]
    return [
        [f"-skip-testing:PiruTests/{name}" for group in others for name in group],
        *[[f"-only-testing:PiruTests/{name}" for name in group] for group in others],
    ]


def record_durations(results: list[Path]) -> None:
    durations: dict[str, float] = {}

    def visit(node: dict) -> None:
        if node.get("nodeType") == "Test Case":
            suite = node["nodeIdentifier"].split("/")[0]
            # A parameterized test reports one case's time; its cases are its children.
            cases = [
                child for child in node.get("children", []) if child.get("nodeType") == "Arguments"
            ]
            seconds = sum(case.get("durationInSeconds", 0) for case in cases or [node])
            durations[suite] = durations.get(suite, 0) + seconds
            return
        for child in node.get("children", []):
            visit(child)

    for result in results:
        read = subprocess.run(
            [
                "xcrun",
                "xcresulttool",
                "get",
                "test-results",
                "tests",
                "--compact",
                "--path",
                result,
            ],
            capture_output=True,
        )
        if read.returncode != 0:
            return
        for node in json.loads(read.stdout)["testNodes"]:
            visit(node)
    # Only a type's name works as a suite filter; a test outside any suite has another shape.
    suites = {name: seconds for name, seconds in durations.items() if name.isidentifier()}
    DURATIONS.write_text(json.dumps(suites, indent=1))


class TestProcess:
    """One xcodebuild running tests, with its log and its cutoffs."""

    def __init__(self, name: str, xctestrun: Path, where: str, selection: list[str], scratch: Path):
        self.log = LOGS / f"test-{name}.log"
        self.log.unlink(missing_ok=True)
        self.result = scratch / f"{name}.xcresult"
        self.cut_off: str | None = None
        self.start = time.monotonic()
        command = [
            "xcodebuild",
            "test-without-building",
            "-xctestrun",
            xctestrun,
            "-destination",
            where,
        ]
        command += ["-parallel-testing-enabled", "NO", "-test-timeouts-enabled", "YES"]
        command += ["-default-test-execution-time-allowance", str(TEST_TIMEOUT)]
        command += ["-resultBundlePath", self.result, *selection]
        with self.log.open("wb") as output:
            self.process = subprocess.Popen(
                command,
                stdout=output,
                stderr=subprocess.STDOUT,
                # A killed xcodebuild leaves helpers that wedge the next run; its group takes them along.
                start_new_session=True,
                env={**os.environ, "TEST_RUNNER_PIRU_REPO_ROOT": str(REPO)},
            )

    @property
    def text(self) -> str:
        return self.log.read_text(errors="replace")

    def is_running(self) -> bool:
        if self.process.poll() is not None or self.cut_off:
            return False
        elapsed = time.monotonic() - self.start
        if elapsed > RUN_TIMEOUT:
            self.cut_off = f"still running after {RUN_TIMEOUT}s"
        elif elapsed > STARTUP_TIMEOUT and not STARTED.search(self.text):
            self.cut_off = f"no test started in {STARTUP_TIMEOUT}s"
        return self.cut_off is None

    def stop(self) -> None:
        if self.process.poll() is not None:
            return
        os.killpg(self.process.pid, signal.SIGTERM)
        with contextlib.suppress(subprocess.TimeoutExpired):
            self.process.wait(5)
        with contextlib.suppress(ProcessLookupError):
            os.killpg(self.process.pid, signal.SIGKILL)
        self.process.wait()

    def count(self) -> int:
        return sum(int(found) for found in COUNT.findall(self.text))

    def report(self) -> int:
        """Print this process's failures and return its exit code."""
        for line in list(dict.fromkeys(FAILURE.findall(self.text)))[:40]:
            print(f"✘ {in_checkout(line)}")
        if self.cut_off:
            print(f"✗ CUT OFF: {self.cut_off}. Log: {self.log}\n{self.text[-1500:]}")
            return 124
        # A filter that matches nothing exits 0, so an empty run is a failure here.
        if self.count() == 0:
            print(f"✗ No tests ran. Log: {self.log}\n{self.text[-1500:]}")
            return 125
        return self.process.returncode


def run_tests(where: str, ios: bool, only: list[str]) -> int:
    start = time.monotonic()
    whole_mac_suite = not only and not ios
    if whole_mac_suite and DURATIONS.exists():
        selections = split(json.loads(DURATIONS.read_text()), HOST_COUNT)
    else:
        selections = [[f"-only-testing:PiruTests/{name}" for name in only]]

    products = None if ios else mac_products()
    with tempfile.TemporaryDirectory(prefix="piru-xc-") as scratch:
        processes: list[TestProcess] = []
        try:
            for index, selection in enumerate(selections):
                xctestrun = newest_xctestrun(ios) if ios else mac_host(index, products)
                name = "ios" if ios else f"mac-{index}"
                processes.append(TestProcess(name, xctestrun, where, selection, Path(scratch)))
            while [process for process in processes if process.is_running()]:
                time.sleep(0.25)
        finally:
            for process in processes:
                process.stop()
        status = max(process.report() for process in processes)
        if whole_mac_suite and status == 0:
            record_durations([process.result for process in processes])

    total = sum(process.count() for process in processes)
    print(f"✘ {total} tests ran, with failures" if status else f"✔ {total} tests passed")
    say(
        f"tests took {time.monotonic() - start:.0f}s. Logs: {LOGS}/test-{'ios' if ios else 'mac-*'}.log"
    )
    return status


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    commands = parser.add_subparsers(dest="command", required=True)
    test = commands.add_parser("test")
    test.add_argument("-only", action="append", default=[], metavar="SUITE")
    test.add_argument("--ios", action="store_true")
    compile_only = commands.add_parser("build")
    compile_only.add_argument("--ios", action="store_true")
    commands.add_parser("run").add_argument("arguments", nargs="*")
    options = parser.parse_args()
    ios = getattr(options, "ios", False)

    with build_lock():
        where = destination(ios)
        say(f"{REPO.name}: {sync()} files differ from the last build")
        build(where, ios, "build-for-testing" if options.command == "test" else "build")
        if options.command == "test":
            return run_tests(where, ios, options.only)
        if options.command == "run":
            app = mac_products() / "Piru.app"
            verify_sandboxed(app, BUNDLE_ID)
            subprocess.run(["open", "-n", app, "--args", *options.arguments], check=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
