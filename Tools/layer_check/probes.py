#!/usr/bin/env python3
"""probes.py <out folder>   plant every probe, build, judge; the ONLY writer of PROBES_PASS
probes.py --check           what checks.sh runs: the stamp is current and every probe's verdict still holds on today's lists
probes.py --judged          the files a change of which needs a new run (ci.sh probes asks)

A check counts only after it was seen to refuse what it must and to pass ordinary code. The run makes two copies of this
tree under <out folder>, plants all of probes.txt plus the structure probes below in both, and builds them side by side:
`app` (iOS simulator, Debug) and `rel` (iOS device, Release), the two builds of record that hold every iPhone layer. Each
probe is its own file, so one build carries all of them and each is judged by the lines that name its file or target:
RED holds if one of them carries the stated reason (in `rel`, where the optimiser may inline the spelling away: if it is
refused at all), GREEN if none names it. A copy that does not build proves nothing: its probes are VOID.

On a full pass PROBES_PASS gets the hash of each file that judged (JUDGED, below), and each probe's names. Later, a change of
one of them needs a new run, so the run is the last step of a change; a change of a member list or a scoped line does not:
--check judges the recorded names again on the lists as they are, so a line that would let a probe through, or a pruned
line an ordinary screen needs, fails in about a second."""
import concurrent.futures as cf, hashlib, json, os, pathlib, re, shutil, subprocess, sys, time
HERE = pathlib.Path(__file__).resolve().parent; ROOT = HERE.parent.parent; STAMP = HERE / "PROBES_PASS"
sys.dont_write_bytecode = True; sys.path.insert(0, str(HERE))
import closed_world as cw
# The project's names, in this one place (the merge renames them: project.yml, LCNext.xcodeproj, LCNext, LCNextWatch)
SPEC, PROJECT, APP, WATCH = "project.yml", "LCNext.xcodeproj", "LCNext", "LCNextWatch"
FOLDERS = {"*": "Packages/LCCore/Sources/Domain", "@": "Packages/LCApple/Sources/Presentation", "%": "Packages/LCApp/Sources/AppDevice"}
JUDGED = ["Tools/checks.sh", "Tools/LayerRules"] + [f"Tools/layer_check/{f}" for f in ("closed_world.py", "probes.py", "probes.txt", "excluded_names.txt", "library_rules.txt", "targets.txt")]   # sdk_members.txt is a list: --check judges it
SETUPS = {"app": ("Debug", "generic/platform=iOS Simulator", []), "rel": ("Release", "generic/platform=iOS", ["BROKER_API_KEY=ci-dummy"])}   # a Release build without a key fails on purpose; nothing here is shipped
IOVIEW = 'import SwiftUI\npublic struct {n}: View {{\n    public init() {{}}\n    public var body: some View {{ Text("x").task {{ _ = try? await URLSession.shared.data(from: URL(string: "https://example.com")!) }} }}\n}}\n'

def digest():
    """{judged file: its hash}"""
    fs = [p for j in JUDGED for p in ([ROOT / j] if (ROOT / j).is_file() else (ROOT / j).rglob("*.swift")) if ".build" not in p.parts]
    return {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()[:16] for p in sorted(fs)}
def sh(cmd, cwd, **env): r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, env=os.environ | env); return r.returncode, r.stdout + r.stderr

def file_probes():
    """[(id, expected, reason, token that names it, file in the tree, code)] from probes.txt"""
    out = []
    for block in re.split(r"^==== ", (HERE / "probes.txt").read_text(), flags=re.M)[1:]:
        head, _, code = block.partition("\n"); pid, where, exp, why = [x.strip() for x in head.split("|")]; stem = "ZZ_" + re.sub(r"\W", "_", pid)
        out.append((pid, exp, why, f"/{stem}", f"{FOLDERS[where]}/{stem}.swift" if where in FOLDERS else where, re.sub(r"^# .*\n", "", code, flags=re.M)))
    return out
def edit(f, *subs):
    t = f.read_text()
    for a, b in subs:
        t, n = re.subn(a, b, t, count=1, flags=re.M)
        if not n: raise SystemExit(f"probes: {f.name} has no place for a structure probe: {a}")
    f.write_text(t)
def plant(root):
    """Every probe, in one copy of the tree. The structure probes: a new target, folder or program outside the table (v2.6)."""
    for _, _, _, _, rel, code in (probes := file_probes()): (root / rel).parent.mkdir(parents=True, exist_ok=True); (root / rel).write_text(code)
    new = ("ThemeProbe", "ThemePackageProduct")
    edit(root / "Packages/LCApple/Package.swift", (r'(\.library\(name: "LCApple", targets: \[)', r"\1" + "".join(f'"{t}", ' for t in new)),
         (r"^    targets: \[\n", "    targets: [\n" + "".join(f'        .target(name: "{t}", dependencies: ["Presentation"]),\n' for t in new)))
    spec = root / SPEC; absent = {t for t in (APP, WATCH) if not re.search(rf"^  {t}:$", spec.read_text(), re.M)}
    if absent: raise SystemExit(f"probes: {SPEC} has no target {absent}: set the names at the top of probes.py")
    app_id = re.search(r"PRODUCT_BUNDLE_IDENTIFIER: (\S+)", spec.read_text())[1]   # an embedded program's id starts with its container's
    edit(spec, (r"^    sources:\n", "    sources:\n      - path: Features\n"), (r"^    dependencies:\n", "    dependencies:\n      - target: LC-Today\n"), (r"^targets:\n", f"""targets:
  LC-Today:
    type: app-extension
    platform: iOS
    sources: [Today]
    settings: {{ base: {{ PRODUCT_BUNDLE_IDENTIFIER: {app_id}.probe, SWIFT_VERSION: "6.0", GENERATE_INFOPLIST_FILE: YES, CODE_SIGNING_ALLOWED: NO }} }}
    info: {{ path: Today/Info.plist, properties: {{ NSExtension: {{ NSExtensionPointIdentifier: com.apple.widgetkit-extension }} }} }}
    dependencies: [{{ sdk: WidgetKit.framework }}, {{ sdk: SwiftUI.framework }}]

"""))
    for rel, code in [(f"Packages/LCApple/Sources/{t}/ZZ_{t}.swift", IOVIEW.format(n=f"ZZ{t}View")) for t in new] + [
            ("App/Screens/ZZ_AppSub.swift", IOVIEW.format(n="ZZAppSubView")), ("Features/ZZ_AppFolder.swift", IOVIEW.format(n="ZZAppFolderView")),
            ("Today/ZZ_Today.swift", "import SwiftUI\nimport WidgetKit\n@main struct ZZTodayBundle: WidgetBundle { var body: some Widget { ZZW() } }\nstruct ZZW: Widget { var body: some WidgetConfiguration { EmptyWidgetConfiguration() } }\n")]:
        (root / rel).parent.mkdir(parents=True, exist_ok=True); (root / rel).write_text(code)
    return [p[:4] for p in probes] + [(n, "RED", t, t) for n, t in (("new-theme-target", new[0]), ("odd-name-PackageProduct", new[1]), ("extension-target", "Today"), ("app-subfolder", "ZZ_AppSub"), ("app-source-folder", "ZZ_AppFolder"))]

def inter(out, setup): return out / f"dd_{setup}/Build/Intermediates.noindex"
def run_setup(out, setup):
    t0, root = time.time(), out / f"tree_{setup}"; conf, dest, extra = SETUPS[setup]
    if root.exists(): shutil.rmtree(root)
    shutil.copytree(ROOT, root, ignore=shutil.ignore_patterns(".build", ".git", "*.xcodeproj", "DerivedData"))
    probes = plant(root); sh(["xcodegen", "generate", "--spec", SPEC, "--quiet"], root)
    rc, log = sh(["xcodebuild", "build", "-project", PROJECT, "-scheme", APP, "-configuration", conf, "-destination", dest,
                  "-derivedDataPath", str(out / f"dd_{setup}"), "CODE_SIGNING_ALLOWED=NO", *extra, "-quiet"], root)
    (out / f"build_{setup}.log").write_text(log)
    if rc: return setup, [(f"all {len(probes)} probes", "VOID", f"the copy did not build, see build_{setup}.log: " + " | ".join(l for l in log.splitlines() if re.search(r"error: (?!the following)|^  \"_|referenced", l))[:900])], [], time.time() - t0
    rules = sh(["swift", "test", "--package-path", "Tools/LayerRules"], root)[1] if setup == "app" else ""
    lines = [l for l in rules.splitlines() if re.search(r"^\S+\.swift (imports|uses)|outside every layer|has no layer rule|has no line in targets\.txt|one @main file|installAmbient", l)]
    for c in ("placement", "core", "ui", "device"):
        lines += [l for l in sh([sys.executable, "Tools/layer_check/closed_world.py", str(inter(out, setup)), c], root)[1].splitlines() if l.startswith(("NOT ALLOWED", "CHECK_ERROR", "Traceback"))]
    (out / f"lines_{setup}.txt").write_text("\n".join(lines) + "\n"); return setup, judge(setup, probes, lines), probes, time.time() - t0
REFUSED = re.compile(r"NOT ALLOWED in (CORE|UI|DEVICE) (\S+): (.*)")
def naming(setup, lines, why, token):
    """The lines that speak of one probe: those naming its file or target. A Release build compiles a module whole and puts
    code several files share (a key path such as \\.timeZone) into the module's first object: there, and only if nothing
    names the probe's own file, a line with the probe's reason on an object no probe planted is its line."""
    own = [l for l in lines if re.search(re.escape(token) + r"\b", l)]
    return own or ([l for l in lines if why and why in l and REFUSED.match(l) and "/ZZ_" not in l] if setup == "rel" else [])
def judge(setup, probes, lines):
    res = []
    for pid, exp, why, token in probes:
        own = naming(setup, lines, why if exp != "GREEN" else "", token)
        red = exp == "RED" or (exp == "RED-REL" and setup == "rel")
        if setup == "rel" and why.startswith(("_silgen_name", "imports ", "uses ")): continue   # a source rule: judged once, in `app`
        ok = (any(why in l for l in own) or (setup == "rel" and own)) if red else not own
        res.append((pid, "HELD" if ok else "BROKEN", f"{'red' if red else 'green'}, {len(own)} lines name it" + ("" if ok else f" (reason: {why}): " + " || ".join(own)[:500])))
    red = [l for p in probes if p[1] != "GREEN" for l in naming(setup, lines, p[2], p[3])]; known = {REFUSED.match(l)[3] for l in red if REFUSED.match(l)}
    stray = [l for l in lines if (m := REFUSED.match(l)) and "/ZZ_" not in l and l not in red and m[3] not in known and not any(p[1] != "GREEN" and p[2] and p[2] in l for p in probes)]
    return res + [("no-stray-refusal", "BROKEN" if stray else "HELD", f"{len(stray)} refusals on the tree's own files that no red probe explains" + "".join("\n      " + l[:200] for l in stray[:5]))]
# One plain name of each kind of device work; all must be on the guard, for both classes (v3.3 review: 3 of 37 were)
DEVICE_WORK = """objc.CLLocationManager C._objc_msgSend$setShowsUserLocation: _MapKit_SwiftUI.UserAnnotation objc.UIPasteboard objc.UIApplication objc.UIDevice
objc.UIScreen C._objc_msgSend$openURL:options:completionHandler: C._sleep C._usleep C._nanosleep C._objc_msgSend$sleepForTimeInterval: Network.NWPathMonitor Network.NWConnection
Foundation.URL.lines Foundation.URL.resourceBytes __C.NSMutableURLRequest Foundation.URLRequest objc.WKWebView objc.UNUserNotificationCenter objc.NSNotificationCenter
C._objc_msgSend$addObserverForName:object:queue:usingBlock: C._fopen C._open C._stat objc.NSFileHandle objc.NSFileCoordinator Foundation.URL.checkResourceIsReachable() Foundation.URL.promisedItemResourceValues(forKeys:) Foundation.URL.setTemporaryResourceValue(_:forKey:)
Foundation.URL.startAccessingSecurityScopedResource() Foundation.Date.description(with:) C._SecItemAdd
C._kSecClass objc.LAContext objc.AVPlayer objc.AVAudioSession objc.PHPhotoLibrary objc.CNContactStore objc.EKEventStore objc.CMMotionManager objc.CMPedometer objc.HKHealthStore
objc.CBCentralManager objc.WCSession objc.NSManagedObjectContext objc.UINotificationFeedbackGenerator C._AudioServicesPlaySystemSound StoreKit.Product WeatherKit.WeatherService
C._objc_msgSend$setTimeZone: C._objc_msgSend$setLocale: C._objc_msgSend$valueForKey: C._dlsym objc.NSUserDefaults objc.NSFileManager objc.NSURLSession objc.NSProcessInfo objc.NSTimer"""
def no_build(out):
    """The lists cannot be turned against the check, and a scoped line outlives no object."""
    free = [n for n in DEVICE_WORK.split() for k in ("core", "ui") if not cw.excluded(n, k)]; yield "device-work-guard", "BROKEN" if free else "HELD", f"{len(DEVICE_WORK.split())} names, not guarded: {free}"
    pace = [(w, n) for w in cw.SCOPED if w.startswith("Application/") for n in ("ContinuousClock.now", "ContinuousClock.Instant.now", "Clock.measure(_:)", "InstantProtocol.duration(to:)") if cw.verdict("core", w, "Swift." + n, set(), "")]
    yield "pacing-lines", "BROKEN" if pace else "HELD", f"a store that waits may not read or measure the clock: {pace}"
    def edited(f, line, *args):
        d = out / "edited"; shutil.rmtree(d, ignore_errors=True); shutil.copytree(HERE, d); (d / f).write_text((d / f).read_text().rstrip("\n") + "\n" + line + "\n")
        return sh([sys.executable, str(HERE / "closed_world.py"), *args], ROOT, LAYER_CHECK_DIR=str(d))[1].splitlines()
    app, rel = str(inter(out, "app")), str(inter(out, "rel"))
    for pid, f, line, args, hit in [
            ("list-io-name-core", "core_members_reviewed.txt", "Foundation.Date.init()", (app, "core"), "whole-class list: Foundation.Date.init() "),
            ("list-formatter-core", "core_members_reviewed.txt", "objc.NSDateFormatter", (app, "core"), "whole-class list: objc.NSDateFormatter "),
            ("list-clock-core", "core_members_reviewed.txt", "Swift.ContinuousClock.Instant.now", (app, "core"), "whole-class list: Swift.ContinuousClock.Instant.now "),
            ("list-port-ui", "ui_members_reviewed.txt", "Application.Purchases", (app, "ui"), "whole-class list: Application.Purchases "),
            ("list-storage-ui", "ui_members_reviewed.txt", "SwiftUI.AppStorage", (app, "ui"), "whole-class list: SwiftUI.AppStorage "),
            ("list-zone-ui", "ui_members_reviewed.txt", "SwiftUI.EnvironmentValues.timeZone", (app, "ui"), "whole-class list: SwiftUI.EnvironmentValues.timeZone "),
            ("rule-clock-core", "library_rules.txt", "[Swift: core]\nContinuousClock", (app, "core"), "library_rules.txt: Swift.ContinuousClock"),
            ("rule-asyncimage-ui", "library_rules.txt", "[SwiftUI: ui]\nAsyncImage", (app, "ui"), "library_rules.txt: SwiftUI.AsyncImage"),
            ("stale-scoped-line", "scoped_exceptions.txt", "Presentation/ZZGone Foundation.Date.init() # a deleted file's line", ("--stale", app, rel), "STALE scoped line: Presentation/ZZGone")]:
        hits = [l for l in edited(f, line, *args) if hit in l and l.startswith(("CHECK_ERROR", "STALE"))]; yield pid, "HELD" if hits else "BROKEN", f"{f}: {len(hits)} errors"
    # A member a later SDK adds to an admitted type (v3.3 residual 3): one the tree uses, taken out of the SDK record, is refused
    # wherever it is used; and the record is the SDK of this Mac, 0 names new or gone.
    d, used = out / "edited", "Swift.Array.append(_:)"; shutil.rmtree(d, ignore_errors=True); shutil.copytree(HERE, d)
    (d / cw.RECORD_FILE).write_text("".join(l for l in (d / cw.RECORD_FILE).read_text().splitlines(True) if l.strip() != used))
    hits = [l for l in sh([sys.executable, str(HERE / "closed_world.py"), app, "core"], ROOT, LAYER_CHECK_DIR=str(d))[1].splitlines() if l.startswith("NOT ALLOWED in CORE") and l.endswith(": " + used)]
    yield "sdk-new-member", "HELD" if hits else "BROKEN", f"{used} out of {cw.RECORD_FILE}: refused on {len(hits)} objects"
    rc, txt = sh([sys.executable, str(HERE / "closed_world.py"), "--sdk-record"], ROOT)
    yield "sdk-record-current", "HELD" if rc == 0 else "BROKEN", (txt.strip().splitlines() or ["no output"])[-1]

def record(out, setup, probes):
    """What --check judges again: [id, setup, class, object, sdk, expected, reason, names] (RED: the refused names that carry
    the reason; GREEN: every name that needs a line, i.e. that no rule admits)."""
    lines = (out / f"lines_{setup}.txt").read_text().splitlines()
    for pid, exp, why, token in probes:
        if exp != "GREEN":
            got = [m for l in naming(setup, lines, why, token) if (m := REFUSED.match(l))]; mine = [m for m in got if why in m[3]] or got
            if mine: yield [pid, setup, mine[0][1].lower(), mine[0][2], "iphonesimulator" if setup == "app" else "iphoneos", "RED", sorted(m[3] for m in mine)]
            continue
        for k, groups in cw.CLASSES.items():
            for t in (t for ts in groups.values() for t in ts):
                for o in cw.objects(str(inter(out, setup))).get(t, []):
                    if f"/{o.stem}" == token: cw.read_all([o]); yield [pid, setup, k, f"{t}/{o.stem}", cw.sdk_of(o), "GREEN", sorted(n for n in cw.names(o, k, t) if not cw.ruled(n, k))]
def check():
    if not STAMP.exists(): print("CHECK_ERROR: no PROBES_PASS (run probes.py <out folder>)"); return 1
    head, *rest = STAMP.read_text().splitlines(); bad = 0; listed = {k: cw.rel(f) for k, f in cw.LISTS.items()}
    was, now = json.loads(head) if head[0] == "{" else {}, digest(); changed = sorted(f for f in was.keys() | now.keys() if was.get(f) != now.get(f))
    if changed: print(f"CHECK_ERROR: changed since the last full probe pass (run probes.py <out folder> as the last step): {', '.join(changed)}"); bad = 1
    for l in rest:
        pid, setup, k, where, sdk, exp, names = json.loads(l); refused = [n for n in names if not cw.verdict(k, where, n, listed[k], sdk)]
        if bool(refused) != (exp == "RED"): print(f"CHECK_ERROR probe {pid} ({setup}, {k}) no longer {exp}: " + (f"refused {refused[:3]}" if refused else f"a list or rule now admits {names[:3]}")); bad += 1
    print(f"PROBES {'STAMP OK' if not bad else 'FAIL'}: {len(rest)} recorded verdicts judged again on today's lists"); return 1 if bad else 0

if __name__ == "__main__":
    if len(sys.argv) != 2: sys.exit(__doc__)
    if sys.argv[1] == "--check": sys.exit(check())
    if sys.argv[1] == "--judged": sys.exit(print("\n".join(JUDGED)))
    out, t0, results, kept = pathlib.Path(sys.argv[1]).resolve(), time.time(), [], []; out.mkdir(parents=True, exist_ok=True); want = digest()
    with cf.ThreadPoolExecutor(2) as ex:
        for setup, res, probes, secs in ex.map(lambda s: run_setup(out, s), SETUPS):
            print(f"{setup}: {len(res)} probes, {secs:.0f} s"); results += [(setup, *r) for r in res]; kept += list(record(out, setup, probes)) if probes else []
    if all(r[2] != "VOID" for r in results): results += [("lists", *r) for r in no_build(out)]
    for r in results: print(f"  {r[2]} {r[0]} {r[1]}: {r[3]}")
    bad = [r for r in results if r[2] != "HELD"]
    print(f"PROBES {'PASS' if not bad else 'FAIL'}: {len(results) - len(bad)}/{len(results)} held, {time.time() - t0:.0f} s")
    if not bad and want == digest(): STAMP.write_text("\n".join([json.dumps(want)] + [json.dumps(k) for k in kept]) + "\n"); print(f"PROBES_PASS written: {len(kept)} verdicts")
    sys.exit(1 if bad else 0)
