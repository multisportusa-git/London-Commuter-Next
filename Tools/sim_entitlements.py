#!/usr/bin/env python3
"""sim_entitlements.py <DerivedData>: every app and extension of a simulator build carries its target's entitlements.

On a simulator the system reads an app's entitlements from its binary's __TEXT,__entitlements section, not from the
signature: WeatherKit's auth service refuses a caller without com.apple.developer.weatherkit there ("Missing entitlement -
exiting", the banner's "--°" of 11 Dec), and an App Group is the same. Xcode writes the section only when the build may
sign. For each target in LCNext.xcodeproj with CODE_SIGN_ENTITLEMENTS, the bundle built from it must be found under
<DerivedData>/Build/Products/*simulator and hold every key and value of that file. 0 tokens, seconds.
"""
import pathlib, plistlib, re, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def expected():
    """{bundle id: entitlements file} from the committed project's build settings."""
    text = (ROOT / "LCNext.xcodeproj/project.pbxproj").read_text()
    out = {}
    for block in re.findall(r"buildSettings = \{(.*?)\n\t\t\t\};", text, re.S):
        e = re.search(r"CODE_SIGN_ENTITLEMENTS = ([^;]+);", block)
        b = re.search(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", block)
        if e and b:
            out.setdefault(b.group(1).strip().strip('"'), set()).add(e.group(1).strip().strip('"'))
    return out


def section(binary):
    """The plist in the binary's __TEXT,__entitlements section, or None when there is none."""
    lc = subprocess.run(["otool", "-l", str(binary)], capture_output=True, text=True).stdout
    m = re.search(r"sectname __entitlements\s+segname __TEXT\s+addr \S+\s+size 0x([0-9a-f]+)\s+offset (\d+)", lc)
    if not m:
        return None
    size, offset = int(m.group(1), 16), int(m.group(2))
    with open(binary, "rb") as f:
        f.seek(offset)
        return plistlib.loads(f.read(size).rstrip(b"\0"))


def main(dd):
    want, found, bad = expected(), set(), []
    if not want:
        sys.exit("SIM ENTITLEMENTS RED: no target with CODE_SIGN_ENTITLEMENTS in LCNext.xcodeproj")
    for info in sorted(pathlib.Path(dd, "Build/Products").glob("*simulator/**/Info.plist")):
        bundle = info.parent
        if bundle.suffix not in (".app", ".appex"):
            continue
        meta = plistlib.loads(info.read_bytes())
        bid = meta.get("CFBundleIdentifier")
        if bid not in want:
            continue
        found.add(bid)
        have = section(bundle / meta["CFBundleExecutable"])
        for rel in sorted(want[bid]):
            need = plistlib.loads((ROOT / rel).read_bytes())
            if have is None:
                bad.append(f"{bundle.name} ({bid}): no __entitlements section; {rel} is not in the binary")
                continue
            for k, v in need.items():
                if have.get(k) != v:
                    bad.append(f"{bundle.name} ({bid}): {k} is {have.get(k)!r}, {rel} says {v!r}")
    for bid in sorted(set(want) - found):
        bad.append(f"{bid}: not built under {dd}/Build/Products/*simulator")
    for b in bad:
        print("MISSING " + b)
    if bad:
        sys.exit(f"SIM ENTITLEMENTS RED: {len(bad)} faults over {len(want)} targets with entitlements")
    print(f"SIM ENTITLEMENTS OK: {len(found)} bundles carry their entitlements ({', '.join(sorted(found))})")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
