#!/usr/bin/env python3
"""The Release build on a connected iPhone, recorded while someone uses it.

    pipeline/perf/phone.py build                       # Release, signed for development, installed
    pipeline/perf/phone.py record journal              # launch and walk the app; Ctrl-C ends it
    pipeline/perf/phone.py record launch-1 --profile launch
    pipeline/perf/phone.py record resume --attach      # the app as it is already running
    pipeline/perf/phone.py record open-insights --profile swiftui --attach   # 5 s of view updates
    pipeline/perf/phone.py stop                        # end the recording in progress, from another shell
    pipeline/perf/phone.py report journal              # <session>/journal.md
    pipeline/perf/phone.py profiles

`run.py` measures the Debug configuration compiled like Release, because the flows it
walks are DEBUG code. This is the build that ships: the app has no harness in it, a
person walks the scenarios, and the recording is cut by the marks `Signposts` leaves
in Points of Interest (launch stages, the screen in front, each write to the dose log).

Recordings land in `<root>/<date>-phone/`, with `<root>` as in `run.py`. The report
is read with `xctrace show`, `toc` and `triage`, so it needs Xcode 27.3.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import plistlib
import re
import signal
import subprocess
import sys
import tempfile
import threading
import time
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import local_paths  # noqa: E402
from run import output_root  # noqa: E402

REPO = Path(__file__).resolve().parents[2]


@dataclass
class Profile:
    about: str
    template: str
    instruments: list[str] = field(default_factory=list)
    # Per instrument, as `xctrace record --show-recording-options` prints them.
    options: dict[str, dict] = field(default_factory=dict)
    # The longest recording, unless `--limit` says otherwise.
    limit: str = "10m"


# Every main-thread stall of two frames or more is a hang worth a row here.
ALL_STALLS = {"hangsThreshold": 33}
# The stack a thread waits in, so a blocked main thread says what it waited for.
WAITING = {"recordWaitingThreads": True}

PROFILES = {
    "walk": Profile(
        "a time profile with hangs and hitches; for walking through the app",
        "Time Profiler",
        ["Hitches"],
        {"Hangs": ALL_STALLS, "Time Profiler": WAITING},
    ),
    "launch": Profile(
        "launch phases, dyld, file reads, thread states",
        "App Launch",
        ["Points of Interest", "Hangs"],
        {"Hangs": ALL_STALLS},
        limit="20s",
    ),
    # Instruments works through every update's causes after the recording ends, and the
    # work grows much faster than the recording: 6 s of a still screen saves in under a
    # minute, 25 s of a launch had not saved after 20.
    "swiftui": Profile(
        "view updates and what caused them, for one interaction",
        "SwiftUI",
        options={"Hangs": ALL_STALLS, "Time Profiler": WAITING},
        limit="5s",
    ),
    "tasks": Profile(
        "Swift tasks and actors: what waited, on whom, for how long",
        "Swift Concurrency",
        options={"Hangs": ALL_STALLS, "Time Profiler": WAITING},
        limit="2m",
    ),
    "data": Profile(
        "SwiftData fetches, saves and faults, with a time profile",
        "Data Persistence",
        ["Time Profiler", "Points of Interest", "Hangs"],
        {"Hangs": ALL_STALLS},
    ),
    "system": Profile(
        "scheduling: what blocked or preempted the main thread",
        "System Trace",
        options={"Hangs": ALL_STALLS},
        limit="30s",
    ),
    "power": Profile("energy by subsystem while the app idles or animates", "Power Profiler"),
    "memory": Profile("allocations and growth", "Allocations", ["Points of Interest"]),
}


# Instruments works through a recording after it ends, and the SwiftUI instrument can
# stay at it for good. Past this, the recorder is ended and the recording is lost.
SAVE_LIMIT = 300


# Between the warning sound and the start sound. The recording runs through it, so the
# time limit is that much longer.
LEAD_IN = 3
UNITS = {"ms": 0.001, "s": 1, "m": 60, "h": 3600}


def seconds(limit: str) -> float:
    """`5s`, `10m`: a time limit as xctrace writes one."""
    unit = next(unit for unit in ("ms", "s", "m", "h") if limit.endswith(unit))
    return float(limit.removesuffix(unit)) * UNITS[unit]


def cue(sound: str) -> None:
    """A sound for someone who is looking at the phone, not at this output."""
    subprocess.Popen(
        ["afplay", f"/System/Library/Sounds/{sound}.aiff"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def log(message: str) -> None:
    print(f"[phone] {message}", flush=True)


def capture(cmd: list, **kwargs) -> str:
    return subprocess.run(
        [str(part) for part in cmd], check=True, text=True, capture_output=True, **kwargs
    ).stdout


# MARK: - Device and build


def phone(wanted: str | None) -> dict:
    """The connected iPhone: the one named by `--device` or `PIRU_PERF_PHONE`, else the only one."""
    with tempfile.NamedTemporaryFile(suffix=".json") as listing:
        capture(["xcrun", "devicectl", "list", "devices", "--json-output", listing.name])
        devices = json.loads(Path(listing.name).read_text())["result"]["devices"]
    phones = []
    for device in devices:
        hardware = device.get("hardwareProperties", {})
        name = device.get("deviceProperties", {}).get("name")
        connected = device.get("connectionProperties", {}).get("tunnelState") == "connected"
        if hardware.get("reality") != "physical" or hardware.get("platform") != "iOS":
            continue
        if wanted and wanted not in (name, hardware.get("udid")):
            continue
        if not wanted and (hardware.get("deviceType") != "iPhone" or not connected):
            continue
        phones.append(
            {"name": name, "udid": hardware["udid"], "model": hardware.get("marketingName")}
        )
    if len(phones) != 1:
        found = ", ".join(p["name"] for p in phones) or "none"
        sys.exit(f"need one connected iPhone (found: {found}); name it with --device")
    return phones[0]


def device_info(udid: str, what: str) -> dict:
    with tempfile.NamedTemporaryFile(suffix=".json") as answer:
        subprocess.run(
            ["xcrun", "devicectl", "device", "info", what, "--device", udid]
            + ["--json-output", answer.name],
            capture_output=True,
        )
        try:
            return json.loads(Path(answer.name).read_text()).get("result", {})
        except json.JSONDecodeError:
            return {}


def await_unlock(udid: str) -> None:
    """A locked phone launches nothing, and xctrace then saves an empty trace."""
    told = False
    deadline = time.time() + 300
    while device_info(udid, "lockState").get("passcodeRequired"):
        if not told:
            log("the phone is locked: unlock it and leave it on the Home Screen")
            told = True
        if time.time() > deadline:
            sys.exit("the phone stayed locked")
        time.sleep(1)


def running_app(udid: str) -> int | None:
    """The app's process on the phone, if it has one."""
    for process in device_info(udid, "processes").get("runningProcesses", []):
        if process.get("executable", "").endswith("/Piru.app/Piru"):
            return process["processIdentifier"]
    return None


def quit_app(udid: str) -> None:
    """Ends the running app, so a launch recording starts from a process that is not there."""
    pid = running_app(udid)
    if pid:
        subprocess.run(
            ["xcrun", "devicectl", "device", "process", "terminate"]
            + ["--device", udid, "--pid", str(pid)],
            capture_output=True,
        )
        time.sleep(2)


def open_app(udid: str, identifier: str) -> None:
    """Opens the app when it is not running: a recorder ends the app it launched, and an
    attached recording needs one to attach to."""
    if running_app(udid) is None:
        log("the app is not running: opening it")
        subprocess.run(
            ["xcrun", "devicectl", "device", "process", "launch", "--device", udid, identifier],
            capture_output=True,
        )
        time.sleep(6)


def build_arguments(udid: str) -> list:
    args = [
        "-project",
        REPO / "Piru.xcodeproj",
        "-scheme",
        "Piru",
        "-configuration",
        "Release",
        "-destination",
        f"platform=iOS,id={udid}",
        "-allowProvisioningUpdates",
    ]
    root = local_paths.build_root()
    if root:
        args += [
            "-derivedDataPath",
            root / "DerivedData",
            "-clonedSourcePackagesDirPath",
            root / "SourcePackages",
            "COMPILATION_CACHE_ENABLE_CACHING=YES",
            f"COMPILATION_CACHE_CAS_PATH={root / 'CompilationCache'}",
        ]
    return args


def built_app(udid: str) -> Path:
    settings = capture(["xcodebuild", *build_arguments(udid), "-showBuildSettings", "-json"])
    for target in json.loads(settings):
        found = target.get("buildSettings", {})
        if found.get("PRODUCT_NAME") == "Piru" and found.get("WRAPPER_EXTENSION") == "app":
            return Path(found["TARGET_BUILD_DIR"]) / found["FULL_PRODUCT_NAME"]
    sys.exit("could not find the Piru app product in the build settings")


def bundle_id(app: Path) -> str:
    with open(app / "Info.plist", "rb") as handle:
        return plistlib.load(handle)["CFBundleIdentifier"]


def build(args: argparse.Namespace) -> int:
    device = phone(args.device)
    log(f"building Piru (Release) for {device['name']}…")
    started = time.time()
    proc = subprocess.run(
        ["xcodebuild", "build", *[str(part) for part in build_arguments(device["udid"])]],
        cwd=REPO,
        text=True,
        capture_output=True,
    )
    if proc.returncode != 0:
        errors = [line for line in proc.stdout.splitlines() if "error:" in line]
        sys.exit("build failed:\n" + "\n".join(errors[:30] or proc.stdout.splitlines()[-30:]))
    app = built_app(device["udid"])
    # A recorder can only launch or attach to a build that allows it.
    entitlements = capture(["codesign", "-d", "--entitlements", "-", "--xml", app])
    if b"get-task-allow" not in entitlements.encode():
        sys.exit(f"{app} is not signed for development: Instruments cannot attach to it")
    log(f"built in {time.time() - started:.0f} s: {app}")
    if not args.no_install:
        capture(["xcrun", "devicectl", "device", "install", "app", "--device", device["udid"], app])
        log(f"installed on {device['name']}; its journal is the one already there")
    return 0


# MARK: - Recording


def session_dir() -> Path:
    folder = output_root() / f"{dt.date.today().isoformat()}-phone"
    folder.mkdir(parents=True, exist_ok=True)
    return folder


def record(args: argparse.Namespace) -> int:
    profile = PROFILES[args.profile]
    device = phone(args.device)
    folder = session_dir()
    trace = folder / f"{args.name}.trace"
    if trace.exists():
        sys.exit(f"{trace} exists; pick another name")
    app = built_app(device["udid"])
    cmd = ["xcrun", "xctrace", "record", "--template", profile.template]
    for instrument in [*profile.instruments, *args.instrument]:
        cmd += ["--instrument", instrument]
    # xctrace takes an instrument's options whole, so the profile's are laid over its defaults.
    settings = json.loads(capture([*cmd, "--show-recording-options"]))
    for instrument, changed in profile.options.items():
        if instrument in settings:
            settings[instrument].update(changed)
    options = folder / f"{args.name}.options.json"
    options.write_text(json.dumps(settings, indent=2))
    cmd += [
        "--device",
        device["udid"],
        "--recording-options",
        str(options),
        "--time-limit",
        f"{seconds(args.limit or profile.limit) + LEAD_IN:g}s",
        "--no-prompt",
        "--output",
        str(trace),
    ]
    cmd += ["--attach", "Piru"] if args.attach else ["--launch", "--", bundle_id(app)]
    meta = {
        "name": args.name,
        "profile": args.profile,
        "template": profile.template,
        "attached": args.attach,
        "device": device["model"],
        "commit": capture(["git", "rev-parse", "--short", "HEAD"], cwd=REPO).strip(),
        "started": dt.datetime.now().isoformat(timespec="seconds"),
    }
    (folder / f"{args.name}.json").write_text(json.dumps(meta, indent=2))
    await_unlock(device["udid"])
    if args.attach:
        open_app(device["udid"], bundle_id(app))
    else:
        quit_app(device["udid"])
    how = "attaching to the running app" if args.attach else "launching the app"
    log(
        f"{args.profile} profile for up to {args.limit or profile.limit}, {how}; "
        "wait for the second sound"
    )
    recorder = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    state = folder / "recording.json"
    state.write_text(json.dumps({"pid": recorder.pid, "name": args.name, "state": "starting"}))
    saving = threading.Timer(SAVE_LIMIT, recorder.kill)

    def ended(*_) -> None:
        if not saving.is_alive() and not saving.finished.is_set():
            cue("Glass")
            log("recording ended; saving the trace, which takes a minute or several")
            saving.start()

    # Ctrl-C reaches xctrace too, which then saves; this process waits for that.
    signal.signal(signal.SIGINT, ended)
    started = False
    try:
        for line in recorder.stdout:
            line = line.rstrip()
            if "Ctrl-C to stop" in line:
                started = True
                state.write_text(
                    json.dumps({"pid": recorder.pid, "name": args.name, "state": "recording"})
                )
                cue("Tink")
                log(f"get ready: it starts in {LEAD_IN} s")
                time.sleep(LEAD_IN)
                cue("Ping")
                log("go: recording. Ctrl-C here, or `phone.py stop`, ends it before its limit")
            elif line:
                log(f"  {line}")
                # Whatever xctrace says once it is recording, it says on the way out.
                if started:
                    ended()
        recorder.wait()
    finally:
        saving.cancel()
        state.unlink(missing_ok=True)
    if recorder.returncode == -signal.SIGKILL:
        sys.exit(
            f"Instruments was still working through the recording after {SAVE_LIMIT} s and "
            f"was ended; what it left is at {trace}. Record less: a shorter --limit, or one action."
        )
    if not trace.exists():
        sys.exit("xctrace wrote no trace")
    dsym = app.parent / f"{app.name}.dSYM"
    if dsym.exists():
        subprocess.run(
            ["xcrun", "xctrace", "symbolicate", "--input", str(trace), "--dsym", str(dsym)],
            capture_output=True,
        )
    log(f"saved {trace}")
    return 0


def stop(_: argparse.Namespace) -> int:
    state = session_dir() / "recording.json"
    if not state.exists():
        sys.exit("no recording in progress")
    recording = json.loads(state.read_text())
    os.kill(recording["pid"], signal.SIGINT)
    log(f"stopping {recording['name']}; the trace takes up to a minute to save")
    deadline = time.time() + 300
    while state.exists() and time.time() < deadline:
        time.sleep(0.5)
    return 0 if not state.exists() else 1


def wait(_: argparse.Namespace) -> int:
    """Returns once the recording in progress has started, for a caller that started it detached."""
    state = session_dir() / "recording.json"
    deadline = time.time() + 180
    while time.time() < deadline:
        if state.exists() and json.loads(state.read_text())["state"] == "recording":
            log("recording")
            return 0
        time.sleep(0.5)
    sys.exit("the recording did not start")


# MARK: - Report


class Trace:
    """One recording, read through `xctrace show`."""

    def __init__(self, path: Path):
        self.path = path
        contents = capture(["xcrun", "xctrace", "toc", path])
        # Static tracks sit at the left margin, above the dynamic ones.
        self.tracks = {
            line
            for line in contents.split("Details for dynamic tracks")[0].splitlines()
            if line and not line.startswith((" ", "├", "└", "│"))
        }
        self.process = self.dynamic("Process", "Piru")
        self.main = self.dynamic("Process/Thread", "/Main Thread")
        self.runs = self.text("list", "runs", str(path), "--verbose")
        # "Duration: 00:00:21.261"
        took = next(line for line in self.runs.splitlines() if line.strip().startswith("Duration:"))
        hours, minutes, seconds = took.split(":", 1)[1].strip().split(":")
        self.length = (int(hours) * 3600 + int(minutes) * 60 + float(seconds)) * 1e9

    def dynamic(self, shape: str, containing: str) -> str | None:
        listed = subprocess.run(
            ["xcrun", "xctrace", "list", "tracks", str(self.path), "--type", shape],
            text=True,
            capture_output=True,
        ).stdout
        return next((line for line in listed.splitlines() if containing in line), None)

    def show(self, track: str, kind: str, detail: str, *more: str, window=None) -> dict:
        """A detail as JSON; an empty one when the trace has no such track or no data in it."""
        cmd = ["xcrun", "xctrace", "show", str(self.path), "--track", track, f"--{kind}", detail]
        if window:
            # xctrace refuses a start of zero.
            start = max(1, int(window[0]))
            cmd += ["--time-start", f"{start}ns", "--duration", f"{int(window[1])}ns"]
        proc = subprocess.run([*cmd, *more, "--format", "json"], text=True, capture_output=True)
        try:
            return json.loads(proc.stdout)
        except json.JSONDecodeError:
            return {}

    def text(self, *arguments: str) -> str:
        proc = subprocess.run(["xcrun", "xctrace", *arguments], text=True, capture_output=True)
        return proc.stdout.strip()


def cell(row: dict, column: str, raw: bool = False):
    found = row.get("columns", {}).get(column, {})
    return found.get("value", 0) if raw else found.get("formatted", "")


def table(headers: list[str], rows: list[list]) -> str:
    if not rows:
        return "_none_\n"
    lines = ["| " + " | ".join(headers) + " |", "|" + "---|" * len(headers)]
    lines += [
        "| " + " | ".join(str(value).replace("|", "\\|") for value in row) + " |" for row in rows
    ]
    return "\n".join(lines) + "\n"


def milliseconds(nanoseconds: float) -> str:
    return f"{nanoseconds / 1e6:,.1f} ms"


def clock(nanoseconds: float) -> str:
    return f"{nanoseconds / 1e9:.2f} s"


def marks(trace: Trace) -> tuple[list[dict], list[dict]]:
    """The app's own intervals and events in Points of Interest, in time order."""
    regions = trace.show("Points of Interest", "list", "List: Regions of Interest").get("rows", [])
    events = trace.show("Points of Interest", "list", "List: Points of Interest").get("rows", [])
    return (
        sorted(regions, key=lambda row: cell(row, "Start", raw=True)),
        sorted(events, key=lambda row: cell(row, "Time", raw=True)),
    )


# A screen passed through on the way to another is not worth a row.
MINIMUM_STAY = 300e6
# A stay that kept the main thread busy this long gets its own functions listed.
DETAIL_FLOOR = 100e6
# Where the main thread sleeps between events.
RUN_LOOP_WAIT = "__CFRunLoopServiceMachPort"


def screens(trace: Trace, events: list[dict]) -> list[tuple[str, float, float]]:
    """Each stretch one screen was in front: its name, start and length in nanoseconds."""
    changes = [
        (cell(row, "Time", raw=True), cell(row, "Message"))
        for row in events
        if cell(row, "Name") == "screen"
    ]
    # A recording that attached to the app sees no mark until the screen changes.
    if not changes or changes[0][0] > MINIMUM_STAY:
        changes.insert(0, (0.0, "(not marked yet)"))
    changes.append((trace.length, ""))
    return [
        (name, start, end - start)
        for (start, name), (end, _) in zip(changes, changes[1:], strict=False)
        if name != "background" and end - start >= MINIMUM_STAY
    ]


def function_name(node: dict) -> str:
    """A profile row's function, with this checkout's source paths made relative."""
    name = node.get("name", "").strip().removesuffix("[disassembly]").strip()
    return name.replace(f"{REPO}/", "")


def is_entry_point(name: str) -> bool:
    return name.startswith("main ") or ".$main()" in name


@dataclass
class MainThread:
    """The main thread over a stretch of a recording, as Time Profiler sampled it."""

    total: float
    # Asleep in the run loop with nothing to do. A profile that records waiting threads
    # samples this too; one that does not leaves it at zero.
    idle: float
    functions: list[dict]

    @property
    def busy(self) -> float:
        return self.total - self.idle

    def by_self(self, top: int) -> list[list]:
        rows = []
        for node in self.functions:
            own, below = cell(node, "Self Weight", raw=True), cell(node, "Weight", raw=True)
            if function_name(node) == "mach_msg2_trap":
                own, below = own - self.idle, below - self.idle
            if own >= 1e6:
                rows.append((own, below, function_name(node)))
        rows.sort(reverse=True)
        return [[milliseconds(own), milliseconds(below), name] for own, below, name in rows[:top]]

    def ours(self, top: int) -> list[list]:
        """The app's own functions, by the time spent in them and under them."""
        rows = [
            (cell(node, "Weight", raw=True), cell(node, "Self Weight", raw=True), node["name"])
            for node in self.functions
            # A source path in this checkout marks the app's code among the system's;
            # the entry point is under everything and says nothing.
            if f"({REPO}/" in node.get("name", "") and not is_entry_point(node["name"])
        ]
        rows.sort(reverse=True)
        return [
            [milliseconds(below), milliseconds(own), function_name({"name": name})]
            for below, own, name in rows[:top]
        ]


def main_thread(trace: Trace, window=None) -> MainThread | None:
    if not trace.main:
        return None
    functions = trace.show(
        trace.main, "calltree", "Profile", "--top-functions", "--include-source-info", window=window
    ).get("nodes", [])
    if not functions:
        return None
    idle = max(
        (
            cell(node, "Weight", raw=True)
            for node in functions
            if function_name(node) == RUN_LOOP_WAIT
        ),
        default=0,
    )
    return MainThread(cell(functions[0], "Weight", raw=True), idle, functions)


def leaves(nodes: list[dict]) -> list[dict]:
    """The rows of a summary tree that no other row hangs from, each with its path of names."""
    parents = {node.get("parentIndex") for node in nodes}
    found = []
    for index, node in enumerate(nodes):
        if index in parents:
            continue
        path, at = [], node
        while at is not None:
            path.append(at.get("name", ""))
            parent = at.get("parentIndex")
            at = nodes[parent] if parent is not None else None
        found.append({**node, "path": list(reversed(path))})
    return found


def swiftui_section(trace: Trace, top: int, window=None) -> str:
    summary = trace.show("SwiftUI", "summary", "Summary: All Updates", window=window).get(
        "nodes", []
    )
    if not summary:
        return "_no SwiftUI updates recorded_\n"
    total = summary[0]
    out = (
        f"{cell(total, 'Count')} updates, {cell(total, 'Duration')} in all, "
        f"longest {cell(total, 'Max Duration')}.\n\n"
    )
    if top == 0:
        return out
    rows = leaves(summary)

    def named(row: dict) -> str:
        # process / module / view / description / category
        parts = [part for part in row["path"][2:] if not part.startswith("[unknown view")]
        return " · ".join(parts[-3:])

    by_time = sorted(rows, key=lambda row: -cell(row, "Duration", raw=True))[:top]
    by_count = sorted(rows, key=lambda row: -cell(row, "Count", raw=True))[:top]
    for title, chosen in (("By time", by_time), ("By count", by_count)):
        out += (
            f"**{title}**\n\n"
            + table(
                ["update", "count", "total", "avg", "max"],
                [
                    [
                        named(row),
                        cell(row, "Count"),
                        cell(row, "Duration"),
                        cell(row, "Avg Duration"),
                        cell(row, "Max Duration"),
                    ]
                    for row in chosen
                ],
            )
            + "\n"
        )
    return out


# `DynamicBody<ViewBodyAccessor<MyMedsHeader>, MainThreadFlags>`: how the instrument
# describes the body of a view made before the recording began, which it cannot name.
UNNAMED_BODY = re.compile(r"(?:Dynamic|Static)Body<\w*BodyAccessor<(\w+)[^>]*>, \w+>$")
DECLARED_TYPE = re.compile(r"\b(?:struct|class|enum|actor)\s+(\w+)")


def app_types() -> set[str]:
    """Every type the app declares, to tell its views from the system's by name."""
    names = set()
    for folder in ("Piru", "Shared"):
        for source in (REPO / folder).rglob("*.swift"):
            names.update(DECLARED_TYPE.findall(source.read_text(errors="ignore")))
    return names


def view_bodies(trace: Trace, top: int) -> str:
    """Which of the app's view bodies SwiftUI visited, and what it did at each visit."""
    visits: dict[str, dict] = defaultdict(lambda: defaultdict(float))
    listed = trace.show("SwiftUI/View Body Updates", "list", "View Body Updates").get("rows", [])
    for row in listed:
        if cell(row, "Module") == "Piru":
            view = visits[cell(row, "View Name")]
            view[cell(row, "Category")] += 1
            view["time"] += cell(row, "Duration", raw=True)
    ours = app_types()
    nodes = trace.show("SwiftUI", "summary", "Summary: All Updates").get("nodes", [])
    for index, node in enumerate(nodes):
        named = UNNAMED_BODY.match(node.get("name", ""))
        if not named or named.group(1) not in ours:
            continue
        view = visits[named.group(1)]
        view["time"] += cell(node, "Duration", raw=True)
        for kind in nodes:
            if kind.get("parentIndex") == index:
                view[kind["name"]] += cell(kind, "Count", raw=True)
    if not visits:
        return "_none of the app's view bodies were visited_\n"
    ranked = sorted(
        visits.items(), key=lambda item: (-item[1]["Update"], -item[1]["Skipped Update"])
    )
    return (
        "Ran again: the body ran for a view already on screen. Skipped: SwiftUI came back "
        "to the view and did not run its body; the time is what deciding that cost. "
        "Made: a first render.\n\n"
        + table(
            ["view", "ran again", "skipped", "made", "time"],
            [
                [
                    name,
                    int(view["Update"]) or "",
                    int(view["Skipped Update"]) or "",
                    int(view["Creation"]) or "",
                    milliseconds(view["time"]),
                ]
                for name, view in ranked[:top]
            ],
        )
    )


def report(args: argparse.Namespace) -> int:
    folder = session_dir() if args.session is None else args.session
    path = folder / f"{args.name}.trace"
    if not path.exists():
        sys.exit(f"no trace at {path}")
    trace = Trace(path)
    meta_file = folder / f"{args.name}.json"
    meta = json.loads(meta_file.read_text()) if meta_file.exists() else {}
    out = [f"# {args.name}\n"]
    out.append(
        f"{meta.get('profile', '?')} profile on {meta.get('device', '?')}, "
        f"commit {meta.get('commit', '?')}, {meta.get('started', '?')}.\n"
    )
    out.append("```\n" + trace.runs + "\n```\n")

    regions, events = marks(trace)
    if regions or events:
        out.append("## Marks\n")
        out.append(
            table(
                ["start", "duration", "mark", "detail"],
                [
                    [
                        clock(cell(row, "Start", raw=True)),
                        cell(row, "Duration"),
                        cell(row, "Name"),
                        cell(row, "Start Message"),
                    ]
                    for row in regions
                ],
            )
        )
        # The screen changes have a section of their own.
        moments = [row for row in events if cell(row, "Name") != "screen"]
        if moments:
            out.append(
                table(
                    ["at", "event", "detail"],
                    [
                        [
                            clock(cell(row, "Time", raw=True)),
                            cell(row, "Name"),
                            cell(row, "Message"),
                        ]
                        for row in moments
                    ],
                )
            )

    if trace.process:
        lifecycle = trace.show(trace.process, "list", "App Lifecycle").get("rows", [])
        if lifecycle:
            out.append("## App lifecycle\n")
            out.append(
                table(
                    ["start", "duration", "what"],
                    [
                        [
                            clock(cell(row, "Start", raw=True)),
                            cell(row, "Duration"),
                            cell(row, "Narrative"),
                        ]
                        for row in lifecycle
                    ],
                )
            )

    if "Hangs" in trace.tracks:
        out.append("## Hangs\n")
        triage = trace.text(
            "triage",
            str(path),
            "--style",
            "hangs",
            "--format",
            "markdown",
            "--limit",
            str(args.top),
        )
        # The triage is a document of its own: drop its title, and nest its headings here.
        body = triage.split("\n", 1)[-1].strip()
        out.append(body.replace("\n### ", "\n#### ").replace("## ", "### ") + "\n")

    hitches = []
    if "Hitches" in trace.tracks:
        hitches = trace.show("Hitches", "list", "All Hitches").get("rows", [])
        out.append(f"## Hitches ({len(hitches)})\n")
        worst = sorted(hitches, key=lambda row: -cell(row, "Duration", raw=True))[: args.top]
        out.append(
            table(
                ["start", "hitch", "likely cause"],
                [
                    [
                        clock(cell(row, "Start", raw=True)),
                        cell(row, "Duration"),
                        cell(row, "Potential Issue"),
                    ]
                    for row in worst
                ],
            )
        )

    thread = main_thread(trace)
    if thread:
        out.append(
            f"## Main thread: {milliseconds(thread.busy)} working or blocked, "
            f"{milliseconds(thread.idle)} idle\n"
        )
        out.append("**By self time**\n\n")
        out.append(table(["self", "with callees", "function"], thread.by_self(args.top)))
        out.append("\n**The app's functions, by the time in and under them**\n\n")
        out.append(table(["with callees", "self", "function"], thread.ours(args.top)))

    if "SwiftUI" in trace.tracks:
        out.append("## The app's view bodies\n")
        out.append(view_bodies(trace, args.top * 3))
        out.append("## SwiftUI updates\n")
        out.append(swiftui_section(trace, args.top))
        long_updates = trace.show("SwiftUI", "list", "Long Updates").get("rows", [])
        worst = sorted(long_updates, key=lambda row: -cell(row, "Duration", raw=True))[: args.top]
        out.append(f"**Long updates ({len(long_updates)})**\n\n")
        out.append(
            table(
                ["start", "duration", "what", "view", "downstream"],
                [
                    [
                        clock(cell(row, "Start", raw=True)),
                        cell(row, "Duration"),
                        cell(row, "Description"),
                        cell(row, "View Name"),
                        cell(row, "Downstream Cost"),
                    ]
                    for row in worst
                ],
            )
        )

    stays = screens(trace, events)
    if stays and thread:
        out.append("## By screen\n")
        stalls = trace.show(trace.process, "list", "Hangs").get("rows", []) if trace.process else []
        rows, details = [], []
        for name, start, length in stays:
            here = main_thread(trace, window=(start, length))
            busy = here.busy if here else 0
            inside = [
                cell(row, "Duration", raw=True)
                for row in stalls
                if start <= cell(row, "Start", raw=True) < start + length
            ]
            dropped = sum(start <= cell(row, "Start", raw=True) < start + length for row in hitches)
            rows.append(
                [
                    clock(start),
                    name,
                    clock(length),
                    milliseconds(busy),
                    f"{100 * busy / length:.0f}%",
                    f"{len(inside)}, longest {milliseconds(max(inside))}" if inside else "",
                    dropped or "",
                ]
            )
            if here and busy >= DETAIL_FLOOR:
                details.append(f"### {name} at {clock(start)}: {milliseconds(busy)} busy\n")
                if "SwiftUI" in trace.tracks:
                    details.append(swiftui_section(trace, 8, window=(start, length)))
                details.append(table(["with callees", "self", "function"], here.ours(8)))
        out.append(
            table(["at", "screen", "for", "main thread busy", "share", "stalls", "hitches"], rows)
        )
        out += details

    target = folder / f"{args.name}.md"
    target.write_text("\n".join(out))
    log(f"wrote {target}")
    return 0


def profiles(_: argparse.Namespace) -> int:
    for name, profile in PROFILES.items():
        extra = f" + {', '.join(profile.instruments)}" if profile.instruments else ""
        print(f"{name:8} {profile.limit:>4}  {profile.template}{extra}: {profile.about}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument(
        "--device", default=os.environ.get("PIRU_PERF_PHONE"), help="the iPhone's name or UDID"
    )
    commands = parser.add_subparsers(dest="command", required=True)

    building = commands.add_parser("build", help="build Release and install it")
    building.add_argument("--no-install", action="store_true")
    building.set_defaults(run=build)

    recording = commands.add_parser("record", help="record a scenario")
    recording.add_argument("name", help="names the trace: journal, launch-cold…")
    recording.add_argument("--profile", choices=PROFILES, default="walk")
    recording.add_argument(
        "--attach", action="store_true", help="record the running app instead of launching it"
    )
    recording.add_argument("--limit", help="longest recording (default: the profile's)")
    recording.add_argument("--instrument", action="append", default=[], help="an extra instrument")
    recording.set_defaults(run=record)

    commands.add_parser("stop", help="end the recording in progress").set_defaults(run=stop)
    commands.add_parser("wait", help="return once the recording has started").set_defaults(run=wait)

    reporting = commands.add_parser("report", help="write <name>.md from a recording")
    reporting.add_argument("name")
    reporting.add_argument("--session", type=Path, help="the folder it is in (default: today's)")
    reporting.add_argument("--top", type=int, default=20, help="rows per table")
    reporting.set_defaults(run=report)

    commands.add_parser("profiles", help="list the recording profiles").set_defaults(run=profiles)

    args = parser.parse_args()
    return args.run(args)


if __name__ == "__main__":
    sys.exit(main())
