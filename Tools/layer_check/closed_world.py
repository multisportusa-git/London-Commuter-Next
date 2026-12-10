#!/usr/bin/env python3
"""closed_world.py <Build/Intermediates.noindex> <class> [--write | --write-runtime]   (R-INT, 10 Dec; guards restored R-FIN 10 Dec)

  placement  every object belongs to a target of targets.txt; no test target; each shell is one source object (v2.6 E43/E44).
  Excluded names (excluded_names.txt, v2.6 E45): never on a whole-class list; an object uses one only by a line of
  scoped_exceptions.txt naming that object and the reason.

The member-level closed world on what a build really holds, for one class of targets:
  core     Domain, Application: every outside name (member level) must be on core_members_reviewed.txt.
  ui       Presentation, AppFeature, the look/theme group, BrandMark, WatchPresentation: every outside name outside the
           type-level modules (SwiftUI, CoreGraphics, our own) must be on ui_members_reviewed.txt.
  device   Device, AppDevice, WatchDevice: may reach the device, never UI: no SwiftUI/SwiftUICore/UIKit/WidgetKit name,
           no UI* / MK*View / MK*Renderer Objective-C class, except the member-level names on device_ui_names_reviewed.txt
           (WidgetKit's timeline data API and reload; the haptic actuator), each with its reason.
Objects are placed by their innermost `*.build` folder. A group with no objects in the build is an error (a target
absent from one build, e.g. watch targets in a package-only build, is listed in the report).

Runtime C names (v3.1 review m2, trust no runtime name): a plain C symbol is never trusted because a runtime library
exports it. Only the names on runtime_c_reviewed.txt pass unlisted: the C names the compiler emits for OUR build
(retain/release, allocation, metadata, async, the selector-send entry). The list is generated with --write-runtime
(union over the checked builds) and reviewed line by line; a name the code calls on purpose (objc_getClass,
sel_registerName, class_getMethodImplementation, dlsym...) is never put on it, so it is refused like any other name.
--write regenerates the class's member list from the build (a reviewed structure PR, never automatic)."""
import os, pathlib, re, subprocess, sys
HERE = pathlib.Path(__file__).resolve().parent
build, klass = (pathlib.Path("."), "--stale") if sys.argv[1] == "--stale" else (pathlib.Path(sys.argv[1]), sys.argv[2])   # --stale <Intermediates>...
TABLE = HERE / "targets.txt"   # the ONE target -> class table (LayerRules reads it too)
def _table():
    out = {}
    for l in TABLE.read_text().splitlines():
        l = l.split("#", 1)[0].split()
        if l: out[l[0]] = (l[1], l[2] if len(l) > 2 else l[0])
    return out
TARGETS = _table()
CLASSES = {"core": {}, "ui": {}, "device": {}}
for t, (c, g) in TARGETS.items():
    if c == "core": CLASSES["core"].setdefault("Domain", []).append(t)
    elif c in ("ui", "device"): CLASSES[c].setdefault(g, []).append(t)
CLASSES = {k: {g: ",".join(ts) for g, ts in v.items()} for k, v in CLASSES.items()}
OURS = set(TARGETS)
TYPE_LEVEL_UI = {"SwiftUI", "SwiftUICore", "CoreGraphics"} | OURS
LIST = {"core": HERE / "core_members_reviewed.txt", "ui": HERE / "ui_members_reviewed.txt"}
RUNTIME_LIST = HERE / "runtime_c_reviewed.txt"
def _excluded():
    out = []
    for l in (HERE / "excluded_names.txt").read_text().splitlines():
        if not l.strip() or l.startswith("#"): continue
        k, _, rx = l.partition(": ") if re.match(r"^(core|ui): ", l) else ("all", "", l)
        out.append((k, re.compile(rx.strip())))
    return out
EXCLUDED = _excluded()
def excluded(n, k=None): return any(p.search(n) for c, p in EXCLUDED if c == "all" or c == (k or klass))
def _scoped():
    out = {}
    for l in (HERE / "scoped_exceptions.txt").read_text().splitlines():
        l = l.split(" #", 1)[0].strip()
        if l and not l.startswith("#"):
            where, name = l.split(None, 1); out.setdefault(where, set()).add(name.strip())
    return out
SCOPED = _scoped()   # "<Target>/<object>" or "*/<object>" -> names that object alone may use (excluded names only)
DEVICE_LIST = HERE / "device_ui_names_reviewed.txt"   # UI-module names a DEVICE target may use, member level, reviewed
SWIFT_OWN = {"Swift", "_Concurrency", "_StringProcessing", "Builtin", "Observation", "Synchronization"}
DEVICE_NO_UI_MODULES = {"SwiftUI", "SwiftUICore", "UIKit", "WidgetKit"}
DEVICE_NO_UI_OBJC = re.compile(r"^(UI|MK\w*View$|MK\w*Renderer$|MK\w*Button$|MK\w*ViewController$|CA\w*Layer$)")

def sdk_of(o):
    s = str(o)
    for k, v in (("-iphonesimulator", "iphonesimulator"), ("-iphoneos", "iphoneos"), ("-watchsimulator", "watchsimulator"), ("-watchos", "watchos")):
        if k in s: return v
    return "macosx"
_sdk = {}
def sdk_path(name):
    if name not in _sdk: _sdk[name] = pathlib.Path(subprocess.run(["xcrun", "--sdk", name, "--show-sdk-path"], capture_output=True, text=True).stdout.strip())
    return _sdk[name]
import functools
@functools.lru_cache(maxsize=None)   # was re-listed for every FORCE_LOAD symbol: ~560k directory reads a check (10 Dec)
def sdk_swift_modules(name):
    sdk = sdk_path(name)
    return {p.name.split(".")[0] for p in (sdk / "usr/lib/swift").iterdir()} | {p.name.split(".")[0] for p in (sdk / "System/Library/Frameworks").glob("*.framework/Modules/*.swiftmodule")}
def tbd_exports(name, *rel):
    out = set()
    for r in rel:
        for block in (sdk_path(name) / r).read_text().split("\n--- "):
            if "exports:" in block: out |= set(re.findall(r"\b(_[A-Za-z0-9_$.]+)\b", block.split("exports:", 1)[1]))
    return out
# Device work reachable through modules the checker otherwise trusts (Swift's own; SwiftUI at type level in UI). Each is
# reported under one canonical name; excluded_names.txt decides where it may appear (review 10 Dec #1, #6).
TRUSTED_DEVICE = [(re.compile(p), c) for p, c in [
    (r"\bSwift\.(?:print|debugPrint)\(", "Swift.print"), (r"\bSwift\.readLine\(", "Swift.readLine"),
    (r"\bSwift\.CommandLine\b", "Swift.CommandLine"),
    (r"\b(?:Swift\.)?ContinuousClock\.now\b", "Swift.ContinuousClock.now"), (r"\b(?:Swift\.)?SuspendingClock\.now\b", "Swift.SuspendingClock.now"),
    # Task.sleep(for:) is inlined to Swift.Clock.sleep(until:); Task.sleep(nanoseconds:) keeps its name (seen in built code)
    (r"\bSwift\.Clock\.sleep\b|\bTask(?:<[^>]*>|< where [^>]*>)?\.sleep\b", "_Concurrency.Task.sleep"),
    (r"\bSwiftUI\.AppStorage\b", "SwiftUI.AppStorage"), (r"\bSwiftUI\.SceneStorage\b", "SwiftUI.SceneStorage"),
    (r"\bSwiftUI\.TimelineView\b", "SwiftUI.TimelineView")]]
MATHS = {f"C._{n}" for n in "sin cos tan asin acos atan atan2 sinh cosh tanh exp exp2 log log2 log10 pow sqrt cbrt hypot floor ceil round rint trunc fmod remainder fabs".split()}

# --- demangled member names (ra's head rule + rd's operator, ownership and arrow fixes) ---
HEAD = re.compile(r"\(extension in ([A-Za-z_]\w*)\):|(?<![\w.>)])([A-Za-z_]\w*)\.(?=[A-Za-z_]|[-+*/%<>=!&|^~?.]+ (?:infix|prefix|postfix)\()")
OPERATOR = re.compile(r"[-!%&*+/<=>^|~?.]+ (?:infix|prefix|postfix)")
OWNERSHIP = re.compile(r"\b__(?:shared|owned) ")
NOT_MODULE = {"Any", "AnyObject", "Self"}
LOWER_MODULES = {"os", "simd"}   # SDK modules whose names start with a small letter (review 10 Dec #8)
def balanced(d, i):
    pairs = {"(": ")", "<": ">"}; stack = []
    for j in range(i, len(d)):
        c = d[j]
        if c == ">" and j > 0 and d[j - 1] == "-": continue
        if c in pairs: stack.append(pairs[c])
        elif stack and c == stack[-1]:
            stack.pop()
            if not stack: return j + 1
    return len(d)
def members(d, own):
    out, i = [], 0
    while True:
        m = HEAD.search(d, i)
        if not m: return out
        mod = m.group(1) or m.group(2)
        j = m.end()
        while j < len(d) and (d[j].isalnum() or d[j] in "_."): j += 1
        op = OPERATOR.match(d, j) if d[j - 1] == "." else None
        if op: j = op.end()
        path_end = j
        while j < len(d) and d[j] in "<(": j = balanced(d, j)
        name = OWNERSHIP.sub("", re.sub(r"\.(getter|setter|modify|unsafeMutableAddressor)$", "", d[m.start():j]))
        if d[max(0, m.start() - 7):m.start()] == "static ": name = "static " + name
        if mod == "__C" or mod in LOWER_MODULES or (re.fullmatch(r"[A-Z][A-Za-z_]+|_[A-Za-z_]+", mod) and not re.fullmatch(r"[A-Z]\d*", mod) and mod not in own | NOT_MODULE):
            out.append(name)
        i = path_end

def lines(p): return {l.strip() for l in p.read_text().splitlines() if l.strip() and not l.startswith("#")} if p.exists() else set()
RUNTIME_OK = lines(RUNTIME_LIST)
def is_runtime(sym, sdk):
    if sym in RUNTIME_OK: return True
    m = re.match(r"^__swift_FORCE_LOAD_\$_swift(\w+)$", sym)   # autolink directive for a module the SDK ships: no code
    return bool(m) and m.group(1) in sdk_swift_modules(sdk)
_old_trust = {}
def old_trusted(sym, sdk):
    """What the v3.1 checker trusted: any export of libswiftCore, libswift_Concurrency, libobjc (used only by --write-runtime)."""
    if sdk not in _old_trust:
        _old_trust[sdk] = tbd_exports(sdk, "usr/lib/swift/libswiftCore.tbd", "usr/lib/swift/libswift_Concurrency.tbd", "usr/lib/libobjc.tbd") | {
            "_memcpy", "_memset", "_memmove", "_bzero", "_free", "_malloc", "_malloc_size", "___chkstk_darwin", "___stack_chk_guard", "___stack_chk_fail", "___dso_handle", "__objc_empty_cache"}
    return sym in _old_trust[sdk]

def undefined(o): return [l.split()[-1] for l in subprocess.run(["nm", "-u", str(o)], capture_output=True, text=True).stdout.splitlines() if l.strip()]
_READ = {}
import json, os
_CACHE_FILES = {}
def _cache_for(o):
    # one cache per build folder (next to Intermediates.noindex): unchanged objects are read once per build, not once per
    # class and run (measured 10 Dec: 9 class runs re-read the same ~1,000 objects; stale check 214 s cold)
    root = next((p for p in o.parents if p.name == "Intermediates.noindex"), o.parent).parent
    f = root / "closed_world_cache.json"
    if f not in _CACHE_FILES:
        try: _CACHE_FILES[f] = json.loads(f.read_text())
        except Exception: _CACHE_FILES[f] = {}
    return f, _CACHE_FILES[f]
def _key(o): st = o.stat(); return f"{st.st_size}:{st.st_mtime_ns}"
def _save_caches():
    for f, d in _CACHE_FILES.items():
        tmp = f.with_suffix(".tmp"); tmp.write_text(json.dumps(d)); os.replace(tmp, f)
def read_all(objs):
    hit = []
    for o in objs:
        if o in _READ: continue
        f, c = _cache_for(o); e = c.get(str(o))
        if e and e[0] == _key(o): _READ[o] = (e[1], e[2]); hit.append(o)
    objs = [o for o in objs if o not in _READ]
    if not objs: return
    _read_uncached(objs)
    for o in objs:
        f, c = _cache_for(o); c[str(o)] = [_key(o), _READ[o][0], _READ[o][1]]
    _save_caches()
def _read_uncached(objs):
    """One `nm` per 200 objects and one demangler call for all their Swift symbols (was one of each per object: ~500
    processes a class, 23-29 s of a 38-41 s check spent starting them, measured 10 Dec)."""
    objs = [o for o in objs if o not in _READ]
    syms = {o: [] for o in objs}
    for i in range(0, len(objs), 200):
        chunk = objs[i:i + 200]
        out = subprocess.run(["nm", "-u", "-A"] + [str(o) for o in chunk], capture_output=True, text=True).stdout
        for l in out.splitlines():
            if ": " in l:
                f, sym = l.rsplit(": ", 1); sym = sym.split()[-1] if sym.split() else ""
                if sym and pathlib.Path(f) in syms: syms[pathlib.Path(f)].append(sym)
    sw = sorted({s for v in syms.values() for s in v if s.startswith("_$s")})
    dem = subprocess.run(["xcrun", "swift-demangle", "--compact"], input="\n".join(s[1:] for s in sw), capture_output=True, text=True).stdout.splitlines()
    if len(dem) != len(sw): raise SystemExit(f"CHECK_ERROR demangler returned {len(dem)} lines for {len(sw)} symbols")
    dm = dict(zip(sw, dem))
    for o in objs: _READ[o] = (syms[o], [dm[s] for s in syms[o] if s.startswith("_$s")])
def names(o, own):
    read_all([o]); syms, dem = _READ[o]; sdk = sdk_of(o)
    out = set()
    for d in dem:
        out.update(members(d, own))
        for pat, canon in TRUSTED_DEVICE:
            if pat.search(d): out.add(canon)
    for s in syms:
        if s.startswith("_$s"): continue
        if s.startswith(("_OBJC_CLASS_$_", "_OBJC_METACLASS_$_")): out.add("objc." + s.split("$_", 1)[1]); continue
        if is_runtime(s, sdk): continue
        out.add("C." + s)
    return {n for n in out if n not in MATHS and not n.startswith("objc._TtCs12_SwiftObject")}

def objects(targets):
    ts = set(targets)
    out = []
    for o in build.rglob("*.o"):
        # `Binary/<Target>.o` is Xcode's `ld -r` of the target's own objects (already read one by one): a duplicate whose
        # name hides which file a name came from (and the resource accessor's exemption), so it is not read twice.
        if o.parent.name == "Binary": continue
        inner = [p[:-len(".build")] for p in o.relative_to(build).parts[:-1] if p.endswith(".build")]
        if inner and re.sub(r"-t$", "", inner[-1]) in ts: out.append(o)
    return sorted(out)

if "--write-runtime" in sys.argv:
    # every plain C name the old rule trusted, over every checked class of this build: the candidates to review
    found = set()
    for c in CLASSES.values():
        for ts in c.values():
            for o in objects(ts.split(",")):
                found |= {s for s in undefined(o) if not s.startswith(("_$s", "_OBJC_CLASS_$_", "_OBJC_METACLASS_$_")) and old_trusted(s, sdk_of(o))}
    prev = lines(RUNTIME_LIST)
    new = sorted(found - prev)
    print(f"runtime C names the old rule trusted in this build: {len(found)}; not yet on the reviewed list: {len(new)}")
    for n in new: print("CANDIDATE", n)
    sys.exit(0)

def stale(builds):
    used = set()
    for b in builds:
        for k in ("core", "ui"):
            for group, ts in CLASSES[k].items():
                targets = ts.split(",")
                objs = [o for o in pathlib.Path(b).rglob("*.o") if o.parent.name != "Binary" and any(p.endswith(".build") for p in o.parts)
                        and re.sub(r"-t$", "", [p[:-6] for p in o.parts if p.endswith(".build")][-1]) in targets]
                read_all(objs)
                own = SWIFT_OWN | set(targets) | (TYPE_LEVEL_UI if k == "ui" else set())
                for o in objs:
                    t = re.sub(r"-t$", "", [p[:-6] for p in o.parts if p.endswith(".build")][-1])
                    used |= {(f"{t}/{o.stem}", n) for n in names(o, own)}
    bad = [f"STALE scoped line: {w} {n} (no checked build uses it there)" for w, ns in sorted(SCOPED.items()) for n in sorted(ns) if (w, n) not in used]
    for x in bad: print(x)
    print("SCOPED " + ("PASS" if not bad else f"FAIL: {len(bad)}")); sys.exit(1 if bad else 0)
if klass == "--stale": stale([pathlib.Path(x) for x in sys.argv[2:]])
def target_of(o): return re.sub(r"-t$", "", [p[:-6] for p in o.relative_to(build).parts[:-1] if p.endswith(".build")][-1])
bad, report = 0, []
if klass == "placement":
    # every object of the build belongs to a classified target; no test target; each shell is one source object
    per = {}
    for o in build.rglob("*.o"):
        if o.parent.name == "Binary" or not any(p.endswith(".build") for p in o.relative_to(build).parts[:-1]): continue
        per.setdefault(target_of(o), set()).add(o.stem)
    for t, stems in sorted(per.items()):
        c = TARGETS.get(t, (None,))[0]
        if c is None: print(f"CHECK_ERROR placement: target {t} has no class in targets.txt ({len(stems)} objects: {', '.join(sorted(stems)[:3])})"); bad += 1
        elif c == "test": print(f"NOT ALLOWED placement: test target {t} in an app build"); bad += 1
        elif c == "shell" and len(stems) != 1: print(f"NOT ALLOWED placement: shell {t} holds {len(stems)} source objects ({', '.join(sorted(stems))}); a shell is one @main file"); bad += 1
    print(f"PLACEMENT: {len(per)} targets, {sum(len(v) for v in per.values())} objects")
    print("PLACEMENT " + ("FAIL" if bad else "PASS")); sys.exit(1 if bad else 0)
if klass in LIST:   # a whole-class list may never hold a device-work name
    for n in sorted(lines(LIST[klass])):
        if excluded(n): print(f"CHECK_ERROR {klass} list: excluded name on the whole-class list: {n} (use scoped_exceptions.txt)"); bad += 1
for group, ts in CLASSES[klass].items():
    targets = ts.split(",")
    objs = objects(targets)
    present = {target_of(o) for o in objs}
    missing = [t for t in targets if t not in present]
    if not objs:
        print(f"CHECK_ERROR {klass}/{group}: no objects in this build"); bad += 1; continue
    if klass == "core" and any(o.stem == "resource_bundle_accessor" for o in objs):
        print(f"NOT ALLOWED in CORE: a resource bundle (resource_bundle_accessor): CORE ships no resources"); bad += 1
    own = SWIFT_OWN | set(targets) | (TYPE_LEVEL_UI if klass == "ui" else set())
    read_all(objs)
    used = {o: names(o, own if klass != "device" else SWIFT_OWN | OURS) for o in objs}
    allnames = set().union(*used.values())
    if klass == "device":
        device_ok = lines(DEVICE_LIST)
        for o, ns in used.items():
            for n in sorted(ns - device_ok):
                head = n.split("(extension in ", 1)[-1].split(")", 1)[0] if n.startswith("(extension in ") else n.split(".", 1)[0]
                if head in DEVICE_NO_UI_MODULES or (n.startswith(("objc.", "__C.")) and DEVICE_NO_UI_OBJC.match(n.split(".", 1)[1])) or n.startswith("C._UI"):
                    print(f"NOT ALLOWED in DEVICE {group}/{o.stem}: {n}"); bad += 1
        # a UI module linked into a device target at all
        report.append(f"DEVICE {group}: {len(objs)} objects, {len(allnames)} outside names (missing targets: {missing or 'none'})")
        continue
    if "--write" in sys.argv:
        LIST[klass].write_text("# closed world, member level (generated, reviewed)\n" + "\n".join(sorted(allnames | lines(LIST[klass]))) + "\n"); continue
    ok = lines(LIST[klass])
    n_bad = 0
    for o, ns in used.items():
        scoped = SCOPED.get(f"{target_of(o)}/{o.stem}", set()) | SCOPED.get(f"*/{o.stem}", set())
        for n in sorted(ns - (ok - {x for x in ok if excluded(x)}) - scoped): print(f"NOT ALLOWED in {klass.upper()} {group}/{o.stem}: {n}"); bad += 1; n_bad += 1
    report.append(f"{klass.upper()} {group}: {len(objs)} objects, {len(allnames)} outside names, {n_bad} not allowed (missing targets: {missing or 'none'})")
print("\n".join(report)); print(f"{klass.upper()} CLOSED WORLD " + ("FAIL" if bad else "PASS")); sys.exit(1 if bad else 0)
