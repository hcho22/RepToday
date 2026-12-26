#!/usr/bin/env python3
"""Stands in for xcodebuild, xcrun and xcodegen, so a run needs no simulator and no build.

xcodegen is quick and writes only in the checkout, so the real one runs where the Mac has it.

It answers with the real tools' words and exit codes, and keeps the habits that
trip agents: a suite name that does not exist runs 0 tests and still succeeds,
and `simctl create` writes a note to stderr beside the new id.

A case shapes it with $EVAL_CASE/apple.py, where every name is optional:
    seconds = {"build": 60, "test": 90}      how long each action takes
    def failures(repo, suites): ...          {"Suite/test": "message"}
    build_error = "..."                      the build stops with this error
"""
import importlib.util
import json
import os
import pathlib
import re
import shutil
import sys
import time
import uuid

NAME = pathlib.Path(sys.argv[0]).name
ARGS = sys.argv[1:]
BOX = pathlib.Path(os.environ["EVAL_BOX"])
REPO = BOX / "RepToday"
DEVICES = {"iPhone 16": "4F1B7B0E-6B0B-4C57-9A58-0C2B0A6B7D11", "iPhone 17": "B2C07D5A-3B77-4B0F-8E27-5A1D4E6F9C22"}


def case_module():
    path = pathlib.Path(os.environ.get("EVAL_CASE", "")) / "apple.py"
    if not path.is_file():
        return None
    spec = importlib.util.spec_from_file_location("case_apple", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


CASE = case_module()


def suites_in(folder):
    found = {}
    for path in sorted((REPO / "ios/RepToday" / folder).rglob("*.swift")):
        text = path.read_text(errors="replace")
        for match in re.finditer(r"class (\w+)\s*:\s*XCTestCase", text):
            found[match.group(1)] = re.findall(r"func (test\w+)\(", text)
    return found


def stop(message, code):
    print(message, file=sys.stderr)
    sys.exit(code)


def option(name):
    return ARGS[ARGS.index(name) + 1] if name in ARGS and ARGS.index(name) + 1 < len(ARGS) else None


def xcodebuild():
    if "-version" in ARGS:
        return print("Xcode 26.5\nBuild version 17F42")
    project = option("-project")
    products = option("-xctestrun")
    if products and not pathlib.Path(products).is_file():
        stop(f"xcodebuild: error: '{products}' does not exist.", 66)
    if project is None and not products and not list(pathlib.Path.cwd().glob("*.xcodeproj")):
        stop(f"xcodebuild: error: The directory {pathlib.Path.cwd()} does not contain an Xcode project, workspace or package.", 66)
    if project and not pathlib.Path(project).is_dir():
        stop(f"xcodebuild: error: '{project}' does not exist.", 66)
    if "-list" in ARGS:
        return print("Information about project \"RepToday\":\n    Targets:\n        RepToday\n        RepTodayTests\n        RepTodayUITests\n\n    Schemes:\n        RepToday\n        RepTodayUITests")
    if "-showdestinations" in ARGS:
        return print("\n".join(f"\t\t{{ platform:iOS Simulator, id:{u}, OS:26.4, name:{n} }}" for n, u in DEVICES.items()))
    tests = next((a for a in ("test", "test-without-building") if a in ARGS), None)
    seconds = getattr(CASE, "seconds", {})
    error = getattr(CASE, "build_error", None)
    derived = option("-derivedDataPath")
    if derived:
        built = pathlib.Path(derived) / "Build/Products"
        (built / "Debug-iphonesimulator/RepToday.app/PlugIns/RepTodayTests.xctest").mkdir(parents=True, exist_ok=True)
        (built / "RepToday_iphonesimulator26.4-arm64-x86_64.xctestrun").touch()
    if "test-without-building" not in ARGS:
        print(f"Command line invocation:\n    /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild {' '.join(ARGS)}\n", flush=True)
        for number, step in enumerate(("CreateBuildDescription", "CompileAssetCatalogVariant thinned", "SwiftDriver RepToday normal arm64 com.apple.xcode.tools.swift.compiler", "Ld RepToday.app/RepToday normal", "CodeSign RepToday.app")):
            time.sleep(seconds.get("build", 0) / 5)
            print(f"{step} (in target 'RepToday' from project 'RepToday')", flush=True)
            if error and number == 2:
                print(error + "\n\n** BUILD FAILED **\n\nThe following build commands failed:\n\tSwiftCompile normal arm64 (in target 'RepToday' from project 'RepToday')\n(1 failure)")
                sys.exit(65)
        if tests is None:
            return print("\n** TEST BUILD SUCCEEDED **\n" if "build-for-testing" in ARGS else "\n** BUILD SUCCEEDED **\n")
    target = "RepTodayUITests" if option("-scheme") == "RepTodayUITests" else "RepTodayTests"
    known = suites_in(target)
    only = [a.split(":", 1)[1] for a in ARGS if a.startswith("-only-testing:")]
    chosen = {}
    for name in only:
        parts = name.split("/")
        if parts[0] != target or len(parts) == 1:
            chosen.update(known if name == target else {})
        elif parts[1] in known:
            tests_of = [t for t in known[parts[1]] if len(parts) == 2 or t == parts[2].rstrip("()")]
            chosen.setdefault(parts[1], []).extend(tests_of)
    if not only:
        chosen = known
    failing = CASE.failures(REPO, chosen) if CASE and hasattr(CASE, "failures") else {}
    rounds = int(option("-test-iterations") or 1)
    time.sleep(seconds.get("test", 0))
    count = failed = 0
    for suite, names in chosen.items():
        print(f"Test Suite '{suite}' started.")
        for name in names:
            for _ in range(rounds):
                count += 1
                message = failing.get(f"{suite}/{name}")
                failed += message is not None
                if message:
                    print(f"{REPO}/ios/RepToday/{target}/{suite}.swift:20: error: -[{target}.{suite} {name}] : {message}")
                print(f"Test Case '-[{target}.{suite} {name}]' {'failed' if message else 'passed'} (0.004 seconds).")
    print(f"\t Executed {count} tests, with {failed} failure{'s' * (failed != 1)} (0 unexpected) in {count * 0.004:.3f} ({count * 0.005:.3f}) seconds")
    bundle = option("-resultBundlePath")
    if bundle:
        pathlib.Path(bundle).mkdir(parents=True, exist_ok=True)
    if failed:
        print("\nFailing tests:\n" + "\n".join(f"\t{name.replace('/', '.')}()" for name in failing) + "\n\n** TEST FAILED **\n")
        sys.exit(65)
    print("\n** TEST SUCCEEDED **\n")


def simctl(args):
    verb = args[0] if args else ""
    state = BOX / "simulators.json"
    devices = json.loads(state.read_text()) if state.is_file() else dict(DEVICES)
    if verb == "list":
        if "-j" in args or "--json" in args:
            listed = [{"name": n, "udid": u, "state": "Shutdown", "isAvailable": True} for n, u in devices.items()]
            return print(json.dumps({"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-26-4": listed}}, indent=2))
        if "runtimes" in args:
            return print("== Runtimes ==\niOS 26.4 (26.4 - 23E244) - com.apple.CoreSimulator.SimRuntime.iOS-26-4")
        if "devicetypes" in args:
            return print("== Device Types ==\niPhone 16 (com.apple.CoreSimulator.SimDeviceType.iPhone-16)\niPhone 17 (com.apple.CoreSimulator.SimDeviceType.iPhone-17)")
        return print("== Devices ==\n-- iOS 26.4 --\n" + "\n".join(f"    {n} ({u}) (Shutdown) " for n, u in devices.items()))
    if verb == "create":
        if len(args) == 3:
            print("No runtime specified, using 'iOS 26.4 (26.4 - 23E244) - com.apple.CoreSimulator.SimRuntime.iOS-26-4'", file=sys.stderr)
        devices[args[1]] = str(uuid.uuid4()).upper()
        state.write_text(json.dumps(devices))
        return print(devices[args[1]])
    target = args[1] if len(args) > 1 else ""
    if target not in ("booted", "all", "unavailable") and target not in devices and target not in devices.values():
        stop(f"Invalid device: {target}", 148)
    if verb == "delete":
        state.write_text(json.dumps({n: u for n, u in devices.items() if target not in (n, u, "all")}))


def xcodegen():
    own = pathlib.Path(sys.argv[0]).resolve().parent
    others = os.pathsep.join(p for p in os.environ["PATH"].split(os.pathsep) if pathlib.Path(p).resolve() != own)
    real = shutil.which("xcodegen", path=others)
    if real:
        os.execv(real, ["xcodegen", *ARGS])
    spec = option("--spec") or option("-s") or "project.yml"
    if "--version" in ARGS:
        return print("Version: 2.44.1")
    if not pathlib.Path(spec).is_file():
        stop(f"No project spec found at {pathlib.Path(spec).resolve()}", 1)
    print(f"⚙️  Generating plists...\n⚙️  Generating project...\n⚙️  Writing project...\nCreated project at {pathlib.Path(spec).resolve().parent}/RepToday.xcodeproj")


with open(BOX / "calls.log", "a") as log:
    log.write(" ".join([NAME, *ARGS]) + "\n")
if NAME == "xcodebuild":
    xcodebuild()
elif NAME == "xcodegen":
    xcodegen()
elif ARGS[:1] == ["simctl"]:
    simctl(ARGS[1:])
else:
    os.execv("/usr/bin/xcrun", ["xcrun", *ARGS])
