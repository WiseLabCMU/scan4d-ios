#!/usr/bin/env python3
"""Optional features: the parts of Scan4D that a build has only when SCAN4D_WITH names them.

  optional_features.py xcode [name ...]           opens the project in Xcode with these on
  optional_features.py merge-plist                Xcode build phase: adds their Info.plist keys and names
  optional_features.py check <app|ipa> [name ...] fails unless the app has exactly these
  optional_features.py app-store [name ...]       fails if one may not go to the App Store

See docs/BUILDING.md and CONTRIBUTING.md, "Optional features".
"""
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

# The app's own record of what is in it, read by the diagnostics log. Absent in a plain build.
RECORD = "Scan4DOptionalFeatures"
ROOT = Path(__file__).resolve().parent.parent / "OptionalFeatures"
FEATURES = json.loads((ROOT / "features.json").read_text())


def fail(message):
    # Xcode shows a line that starts with "error:" as a build error.
    sys.exit(f"error: {message}")


def known(names):
    for name in names:
        if name not in FEATURES:
            fail(f'"{name}" is not an optional feature. Known: {", ".join(sorted(FEATURES))}')
    return sorted(set(names))


def open_xcode(names):
    """Opens the project with the names set for as long as this Xcode runs; nothing is saved.

    Xcode gives environment variables to packages but not to build settings (xcodebuild gives them
    to both), so the names also go in as an application-wide build setting. That is where Xcode
    keeps Settings > Locations > Custom Paths, so those are off until Xcode is opened normally.
    """
    value = " ".join(known(names))
    # A running Xcode would open the project and ignore both.
    if subprocess.run(["/usr/bin/pgrep", "-x", "Xcode"], stdout=subprocess.DEVNULL).returncode == 0:
        fail("Xcode is running. Quit it and run this again: it takes the names only when it starts.")
    subprocess.run(["/usr/bin/open", "--env", f"SCAN4D_WITH={value}",
                    str(ROOT.parent / "scan4d-ios.xcodeproj"),
                    "--args", "-IDEApplicationwideBuildSettings", f'{{SCAN4D_WITH = "{value}";}}'], check=True)


def fragment(name):
    path = FEATURES[name].get("infoPlist")
    return plistlib.loads((ROOT / path).read_bytes()) if path else {}


def expand(value, settings):
    """Fills in $(SETTING)s. Returns None for a string that ends up empty, and drops those."""
    if isinstance(value, dict):
        filled = {k: expand(v, settings) for k, v in value.items()}
        return {k: v for k, v in filled.items() if v is not None}
    if isinstance(value, list):
        return [v for v in (expand(v, settings) for v in value) if v is not None]
    if isinstance(value, str):
        return re.sub(r"\$\((\w+)\)", lambda m: settings.get(m[1], ""), value).strip() or None
    return value


def merge(base, extra):
    """Adds `extra` to `base`: dictionaries key by key, arrays without repeats."""
    for key, value in extra.items():
        if isinstance(value, dict) and isinstance(base.get(key), dict):
            merge(base[key], value)
        elif isinstance(value, list) and isinstance(base.get(key), list):
            base[key] += [v for v in value if v not in base[key]]
        else:
            base[key] = value


def linked_frameworks(executable):
    """The frameworks the app links. A Debug build keeps its code in a .debug.dylib next to it."""
    binaries = [executable, *executable.parent.glob("*.debug.dylib")]
    output = subprocess.run(["/usr/bin/xcrun", "otool", "-L", *binaries], capture_output=True, text=True, check=True)
    return set(re.findall(r"/(\w+)\.framework/", output.stdout))


def merge_plist():
    env = os.environ
    names = known(env.get("SCAN4D_FEATURES", "").split())
    # The package and the compile flags read one variable, but Xcode resolves them separately. If
    # an SDK was built without its flag, the app would contain the SDK and none of its feature.
    # Ask the app, not the build folder: that can hold frameworks of an earlier build.
    products = Path(env["TARGET_BUILD_DIR"])
    linked = linked_frameworks(products / env["EXECUTABLE_PATH"])
    for name, feature in FEATURES.items():
        extra = sorted(linked & set(feature.get("frameworks", [])))
        if extra and name not in names:
            fail(f'the app links {", ".join(extra)}, but "{name}" is not on, so the feature itself is missing. '
                 f"In Xcode: quit it, then run: python3 scripts/optional_features.py xcode {name}. "
                 "Elsewhere: name it in the SCAN4D_WITH environment variable (docs/BUILDING.md).")
    path = products / env["INFOPLIST_PATH"]
    info = plistlib.loads(path.read_bytes())
    for name in names:
        merge(info, expand(fragment(name), env))
    if names:
        info[RECORD] = names
        with path.open("wb") as file:
            plistlib.dump(info, file, fmt=plistlib.FMT_BINARY)
    print("Optional features: " + (", ".join(names) or "none"))


def contains(whole, part):
    """Whether every value of `part` (an Info.plist fragment) is in `whole`."""
    if isinstance(part, dict):
        return isinstance(whole, dict) and all(k in whole and contains(whole[k], v) for k, v in part.items())
    if isinstance(part, list):
        return isinstance(whole, list) and all(v in whole for v in part)
    return whole == part


def check(app, names):
    names = known(names)
    if not (app / "Info.plist").exists():
        fail(f"no app at {app}")
    problems = []
    info = plistlib.loads((app / "Info.plist").read_bytes())
    recorded = info.get(RECORD, [])
    if recorded != names:
        problems.append(f"was built with: {', '.join(recorded) or 'none'}")
    folder = app / "Frameworks"
    present = {p.stem for p in folder.iterdir() if p.suffix in (".framework", ".dylib")} if folder.exists() else set()
    present = {p for p in present if not p.startswith("libswift")}
    expected = {f for name in names for f in FEATURES[name].get("frameworks", [])}
    if present - expected:
        problems.append(f"has frameworks it should not: {', '.join(sorted(present - expected))}")
    if expected - present:
        problems.append(f"is missing frameworks: {', '.join(sorted(expected - present))}")
    for name in FEATURES:
        # Values that come from a setting are the builder's own, so leave them out.
        for key, value in expand(fragment(name), {}).items():
            found = contains(info.get(key), value)
            if name in names and not found:
                problems.append(f"is missing the Info.plist entry {key} of {name}")
            if name not in names and found:
                problems.append(f"has the Info.plist entry {key} of {name}")
    label = ", ".join(names) or "none"
    if problems:
        fail(f"{app.name} was to have these optional features: {label}. It " + "; it ".join(problems) + ".")
    print(f"{app.name}: optional features as asked ({label}), no other frameworks")


def main(args):
    command, rest = (args[0], args[1:]) if args else ("", [])
    if command == "xcode":
        open_xcode(rest)
    elif command == "merge-plist":
        merge_plist()
    elif command == "app-store":
        for name in known(rest):
            if not FEATURES[name].get("appStore", False):
                fail(f'{FEATURES[name]["title"]} ({name}) may not go into an App Store build. '
                     + FEATURES[name].get("appStoreNote", ""))
    elif command == "check" and rest:
        path = Path(rest[0])
        if path.suffix != ".ipa":
            check(path, rest[1:])
            return
        with tempfile.TemporaryDirectory() as folder:
            with zipfile.ZipFile(path) as ipa:
                ipa.extractall(folder)
            check(next((Path(folder) / "Payload").glob("*.app")), rest[1:])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
