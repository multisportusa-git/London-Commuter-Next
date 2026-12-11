#!/usr/bin/env python3
"""closed_world.py <Build/Intermediates.noindex> placement|core|ui|device      one class of one build
closed_world.py --stale <Intermediates>...                                    scoped lines no checked build uses
closed_world.py --regen [--add] <Intermediates>...                            THE command after code moved: prune and report
closed_world.py --sdk-record [--write]                                        the pinned SDK's names again (sdk_members.txt): NEW, gone

The member-level closed world on what a build really holds. Every name an object takes from outside its layer is read from
the built object (nm, demangled) and must be admitted; a name nothing admits is refused. There is no module that passes as
a module, and no list of forbidden spellings decides a verdict (finding M1 of the v3.2 review: `ContinuousClock.Instant.now`,
`dump`, `AsyncImage` and the rider's zone passed because Swift's library and SwiftUI were trusted whole and only listed
spellings were refused). Four files admit, in this order of width:
  library_rules.txt            Swift's library and Foundation's values (core, ui) and SwiftUI (ui): by declaring type, the plain parts only,
                               and only names the pinned SDK holds (sdk_members.txt): a member a later SDK adds is refused until
                               the record is made again and its NEW names are read (v3.3 residual 3).
  core_members_reviewed.txt,   everything else a class may use: UIKit, C and Objective-C names, and single Swift, Foundation or
  ui_members_reviewed.txt      SwiftUI members no rule covers. Member level, generated from the builds of record, reviewed.
  scoped_exceptions.txt        one name in ONE object, with its reason: the only way to a device-work name.
  runtime_c_reviewed.txt       C names the compiler emits for our build (retain, metadata, async...): never a name code calls.
excluded_names.txt is a guard on those files, not a verdict: a device-work name on a whole-class list or rule is an error.

Classes (targets.txt, the one table):
  placement  every object belongs to a listed target; no test target; each shell is one source object (v2.6 E43/E44)
  core       Domain, Application
  ui         Presentation, AppFeature, the look group, BrandMark, WatchPresentation: no name of the Device layer and no port
             (the protocols of Application marked `port` in targets.txt). Composition, AppScene and the shells are judged
             here too, with both allowed: they wire
  device     Device, AppDevice, WatchDevice: may reach the device, never UI, and never the rider's words: no copy table type
             (targets.txt `words`) and none of the SDK's wording (excluded_names.txt `device:`), whatever line (v3.3 FD1). A name is UI by where the SDK DEFINES it, not by
             its prefix (v3.2 m5): declared or exported by a UI framework, declared in a header that imports one, or a
             class whose superclass chain reaches one (MKUserTrackingBarButtonItem is a UIBarButtonItem), read in the SDK. device_ui_names_reviewed.txt holds
             the few such names an adapter may use (WidgetKit's timeline data, the haptic actuator), each with its reason.
A group with no objects in the build is an error; a target absent from one build is named in the report.

What a first use costs. Ordinary screens and core code need no line. A name outside the rules fails with its exact text:
add that text to the class's member list (or, for device work, a scoped line with the reason) in the same PR; the code
owner reads the line. checks.sh then replays the probes' names on the new lists in about a second (probes.py --check): no
probe build is needed for a list line, only for a change of the code and tables named there.

Read both iPhone builds. A Release build compiles a module whole: it inlines small functions into their callers and puts
code files share (a key path such as \\.openURL) into the module's first object, so a name may be refused on another file
of the same module, or pass on a scoped line of that object. The Debug build names the file that wrote it."""
import functools, json, os, pathlib, re, subprocess, sys
HERE = pathlib.Path(os.environ.get("LAYER_CHECK_DIR") or pathlib.Path(__file__).resolve().parent)   # the runner points it at an edited copy
def rows(f): return [l.split(" #", 1)[0].strip() for l in (HERE / f).read_text().splitlines() if l.strip() and not l.startswith("#")]
def rel(f): return set(rows(f))

TABLE = {l.split()[0]: (l.split() + l.split()[:1])[1:3] for l in (x.split("#")[0] for x in rows("targets.txt")) if l.split()}
TARGETS = {t: c for t, c in TABLE.items() if "." not in t}                  # the dotted names are Application's protocols
PORT = re.compile(r"\b(%s)\b" % "|".join(re.escape(t) for t, (c, _) in TABLE.items() if c == "port"))
CLASSES = {"core": {"Domain": [t for t, (c, _) in TARGETS.items() if c == "core"]}, "ui": {}, "device": {}}
for t, (c, g) in TARGETS.items():
    if c in ("ui", "device"): CLASSES[c].setdefault(g, []).append(t)
    if c in ("root", "shell"): CLASSES["ui"].setdefault("Root", []).append(t)   # it wires: no view's rule is too narrow for it
OURS = set(TARGETS)
LISTS = {"core": "core_members_reviewed.txt", "ui": "ui_members_reviewed.txt", "device": "device_ui_names_reviewed.txt"}
WORDS_T = re.compile(r"\b(%s)\b" % "|".join(re.escape(t) for t, (c, _) in TABLE.items() if c == "words") or "(?!)")   # the copy table's types
EXCLUDED = [(m[1] or "all", re.compile(m[2])) for m in (re.match(r"(?:(core|ui|device): )?(.*)", l) for l in rows("excluded_names.txt"))]
def excluded(n, k): return k != "device" and (bool(PORT.fullmatch(n)) or any(p.search(n) for c, p in EXCLUDED if c in ("all", k)))
def words(n):
    """The rider's words or a type made to show them: the copy table's types (targets.txt `words`) and the SDK's own wording
    (excluded_names.txt `device:` lines). Never a Device adapter's, and no line admits one there (v3.3 FD1)."""
    return bool(WORDS_T.fullmatch(n)) or any(p.search(n) for c, p in EXCLUDED if c == "device")
SCOPED = {}   # "<Target>/<object>" -> the names that object alone may use; "X*" admits every name that starts with X
for l in rows("scoped_exceptions.txt"): SCOPED.setdefault(l.split(None, 1)[0], set()).update(l.split(None, 1)[1].split(" ; "))
def covers(line, n): return n.startswith(line[:-1]) if line.endswith("*") else n == line

# --- the rules for Swift's library, SwiftUI and Symbols ---------------------------------------------------------------------------
FAMILY = dict.fromkeys(["Swift", "_Concurrency", "_StringProcessing", "Observation", "Synchronization"], "Swift") | dict.fromkeys(["SwiftUI", "SwiftUICore"], "SwiftUI") | {"Symbols": "Symbols", "Foundation": "Foundation"}
RULES, PLAIN = {k: {f: set() for f in sorted(set(FAMILY.values()))} for k in CLASSES}, set()
for l in rows("library_rules.txt"):
    if l == "[plain]": sect = None
    elif l.startswith("["):
        m = re.match(r"\[(Swift|SwiftUI|Symbols|Foundation)(?: ([\w.]+))?: ([\w ]+)\]$", l); sect = (m[1], m[2] or "", m[3].split())
    elif sect is None: PLAIN |= set(l.split())
    else:
        for k in sect[2]: RULES[k][sect[0]] |= {sect[1] + w for w in (l.split() if "!" not in l else re.findall(r"!\w+\([\w:]*\)", l))}

def ruled(n, klass):
    """Does a rule of library_rules.txt admit this library name, and does the pinned SDK hold it (sdk_members.txt)? A member a
    later SDK adds to an admitted type is refused until the record is made again and its diff reviewed (v3.3 residual 3)."""
    return by_type(n, klass) and n.split(" : ")[0] in RECORD                # `Foundation.Date : Swift.Decodable`: the type is the SDK's
def by_type(n, klass):
    """Does a rule of library_rules.txt admit this library name by its declaring type? `n` is a canonical name: Swift.Array.append(_:)"""
    static = n.startswith("static "); fam, _, path = n.removeprefix("static ").partition(".")
    words = RULES[klass].get(fam)
    if not words or path.endswith("}"): return False                       # {..}: a type in its signature that is not plain
    ids = re.match(r"\w*(?:\.\w+)*", path)[0].split("."); args = path[path.index("("):] if "(" in path else ""
    if ids == [""]: return True                                             # a free operator (===, ??): no type of its own, values only
    if "!" + ids[-1] + args in words: return False
    if fam == "Foundation" and excluded(n, klass): return False            # its types hold device state too: now, current, contentsOf
    if "=" + ".".join(ids) in words or ".".join(ids) + args in words: return True
    for i in range(len(ids), 0, -1):
        word, rest = ".".join(ids[:i]), ids[i:]
        if word not in words and "+" + word not in words: continue
        if fam == "Foundation" and word in words and rest and (static or rest[0] in ("init", "__allocating_init")) and rest[0][0] != "_": return False
        return fam == "Swift" or not any(x[:1].isupper() or x[:2].strip("_")[:1].isupper() for x in rest if x != "Type")
    return False

# --- the members of the pinned SDK (v3.3 residual 3) --------------------------------------------------------------------------
# A rule admits a declaring type, so a member a later SDK adds to it would pass unseen. sdk_members.txt records every name of
# the rules' families that the pinned SDK declares, in this checker's canonical form, read from both places a name of a built
# object can come from: the .tbd files (what the libraries export) and the .swiftinterface files (also what is inlined or
# emitted into our objects: @inlinable, @_alwaysEmitIntoClient, @usableFromInline). ruled() admits only names on it.
# `--sdk-record` reads the SDKs on this Mac again and prints each NEW name and the GONE count: red until the file is written
# (`--write`), whose diff the code owner reads. A different SDK than the one recorded is a CHECK_ERROR of every class check.
RECORD_FILE, RECORD_SDKS = "sdk_members.txt", ("iphoneos", "iphonesimulator", "watchos", "watchsimulator")
LIBS = {m: (f"usr/lib/swift/libswift{m}.tbd", f"usr/lib/swift/{m}.swiftmodule") for m in ("Swift", "_Concurrency", "_StringProcessing", "Observation", "Synchronization")} | \
       {f: (f"System/Library/Frameworks/{f}.framework/{f}.tbd", f"System/Library/Frameworks/{f}.framework/Modules/{f}.swiftmodule") for f in ("SwiftUI", "SwiftUICore", "Foundation", "Symbols")}
LIBS["Swift"] = ("usr/lib/swift/libswiftCore.tbd", LIBS["Swift"][1])
RECORD = rel(RECORD_FILE) if (HERE / RECORD_FILE).exists() else set()
def xcrun(sdk, what): return subprocess.run(["xcrun", "--sdk", sdk, what], capture_output=True, text=True).stdout.strip()
@functools.lru_cache(maxsize=None)
def sdk_stamp(): return " ".join(f"{s}={xcrun(s, '--show-sdk-version')}/{xcrun(s, '--show-sdk-build-version')}" for s in RECORD_SDKS)
def record_stamp(): return next((l[6:] for l in (HERE / RECORD_FILE).read_text().splitlines() if l.startswith("# sdk ")), "none") if (HERE / RECORD_FILE).exists() else "none"
_MODS = r"(?:(?:@[\w.:]+(?:\((?:[^()]|\([^()]*\))*\))?|public|open|internal|package|private|fileprivate|static|class|final|mutating|nonmutating|override|convenience|required|nonisolated|dynamic|indirect|optional|lazy|weak|unowned|consuming|borrowing|__consuming|isolated|distributed|prefix|postfix|infix|(?:public|internal|private|package)\(set\))\s+)*"
_TYPE = re.compile(r"^\s*" + _MODS + r"(struct|class|enum|protocol|actor|extension)\s+([\w.:`]+)")
_MEMBER = re.compile(r"^\s*" + _MODS + r"(func|init|subscript|var|let|case|typealias|associatedtype)\b(.*)$")
def _labels(s, i, sub):
    """The argument labels of the parameter list that opens at s[i], as canonical() writes them: `repeating:count:`."""
    depth, start, ps = 0, i + 1, []
    for j in range(i, len(s)):
        if s[j] in "([<": depth += 1
        elif s[j] in ")]>" and not (s[j] == ">" and s[j - 1] == "-"):
            depth -= 1
            if depth == 0: ps.append(s[start:j]); break
        elif s[j] == "," and depth == 1: ps.append(s[start:j]); start = j + 1
    out = ""
    for p in (p for p in ps if p.strip()):
        m = re.match(r"\s*(?:@\w+(?:\([^)]*\))?\s+)*`?(\w+)`?(?:\s+(`?\w+`?))?\s*:", p)
        out += ("_" if not m or (sub and not m[2]) else m[1]) + ":"
    return out
def interface_names(text, fam):
    """Every name a .swiftinterface declares, canonical: types, members (with @inlinable bodies skipped), free functions."""
    out, stack = set(), []   # the type each open brace belongs to; None for a body
    for line in text.splitlines():
        line = re.sub(r'"(?:\\.|[^"\\])*"', '""', line).split("//", 1)[0]
        ctx = stack[-1] if stack else ""
        if ctx is not None and (m := _TYPE.match(line)):
            path = re.sub(r"<.*", "", m[2]).replace("`", "")
            if m[1] == "extension": path = re.sub(r"\b\w+::", "", path) if "::" in path else path.split(".", 1)[-1]   # always module-qualified
            elif ctx: path = ctx + "." + path
            out.add(f"{fam}.{path}"); n = line.count("{") - line.count("}")
            if n > 0: stack += [path] + [None] * (n - 1)
            elif n < 0: del stack[n:]
            continue
        if ctx is not None and (m := _MEMBER.match(line)):
            kind, rest = m[1], m[2]; base = f"{fam}.{ctx}." if ctx else f"{fam}."
            pre = "static " if fam == "Foundation" and re.search(r"\b(static|class)\s+" + kind, line) else ""
            if kind == "func" and (n := re.match(r"\s*(`?\w+`?|[^\s(<\w`]+)\s*(<(?:[^<>]|<[^<>]*>)*>)?\s*\(", rest)):
                name = n[1].strip("`")
                labels = _labels(rest, n.end() - 1, False)
                if not re.match(r"\w", name):   # an operator: its fixity, and no argument labels (lhs, rhs are inner names)
                    name += " " + next((f for f in ("prefix", "postfix") if re.search(rf"\b{f}\s+func", line)), "infix"); labels = "_:" * labels.count(":")
                out.add(f"{pre}{base}{name}({labels})")
            elif kind in ("init", "subscript") and (n := re.match(r"\s*[?!]?\s*(<(?:[^<>]|<[^<>]*>)*>)?\s*\(", rest)):
                out.add(f"{pre}{base}{kind}({_labels(rest, n.end() - 1, kind == 'subscript')})")
            elif kind in ("var", "let"): out |= {pre + base + v for v in re.findall(r"(?:^|,)\s*`?(\w+)`?\s*:", rest)}
            elif kind == "case": out |= {base + v for v in re.findall(r"(?:^|,)\s*`?(\w+)`?", re.sub(r"\([^)]*\)", "", rest.split("=")[0]))}
            elif (n := re.match(r"\s*`?(\w+)", rest)): out.add(base + n[1])
        n = line.count("{") - line.count("}")
        if n > 0: stack += [None] * n
        elif n < 0: del stack[len(stack) + n:]
    if stack: raise SystemExit(f"CHECK_ERROR sdk record: a .swiftinterface of {fam} did not close its braces ({len(stack)} open)")
    return out
def sdk_names():
    """Every canonical name of the rules' families that the SDKs on this Mac declare or export."""
    syms, out = set(), set()
    for sdk in RECORD_SDKS:
        root = pathlib.Path(xcrun(sdk, "--show-sdk-path"))
        for m, (tbd, mod) in LIBS.items():
            syms |= set(re.findall(r"_\$s[A-Za-z0-9_]+", (root / tbd).read_text(errors="replace")))
            iface = sorted(f for f in (root / mod).glob("*.swiftinterface") if ".private." not in f.name)
            if not iface: raise SystemExit(f"CHECK_ERROR sdk record: no .swiftinterface for {m} in {sdk}")
            out |= interface_names(iface[0].read_text(), FAMILY[m])
    sw = sorted(syms); dem = subprocess.run(["xcrun", "swift-demangle", "--compact"], input="\n".join(x[1:] for x in sw), capture_output=True, text=True).stdout.splitlines()
    if len(dem) != len(sw): raise SystemExit(f"CHECK_ERROR demangler returned {len(dem)} lines for {len(sw)} symbols")
    dem = [d.replace("__C.NSDecimal", "Foundation.Decimal") for d in dem]   # as names() reads an object: Decimal is a C type
    return out | {n for d in dem for _, n in members(d) if FAMILY.get(n.removeprefix("static ").split(".", 1)[0])}
def sdk_record(write):
    now, stamp = sdk_names(), sdk_stamp(); new, gone = sorted(now - RECORD), sorted(RECORD - now)
    for n in new[:200]: print(f"NEW {n}")
    if len(new) > 200: print(f"NEW ... {len(new) - 200} more")
    print(f"SDK RECORD: {len(now)} names in the SDKs ({stamp}), {len(RECORD)} recorded ({record_stamp()}): {len(new)} new, {len(gone)} gone")
    if write:
        (HERE / RECORD_FILE).write_text("# sdk_members.txt: every name of Swift's library, SwiftUI, Symbols and Foundation that the pinned SDK declares or exports, in\n"
            "# closed_world.py's canonical form. A rule of library_rules.txt admits a name only if it is here (v3.3 residual 3). Made by\n"
            "# `closed_world.py --sdk-record --write`, never by hand; on a new SDK the diff is what the code owner reads. Structure file.\n"
            f"# sdk {stamp}\n" + "\n".join(sorted(now)) + "\n")
        print(f"{RECORD_FILE} written: {len(now)} names"); return 0
    return 1 if new or gone or stamp != record_stamp() else 0

# --- names read from a demangled symbol ----------------------------------------------------------------------------------
HEAD = re.compile(r"\(extension in ([A-Za-z_]\w*)\):|(?<![\w.>)])([A-Za-z_]\w*)\.(?=[A-Za-z_]|[-+*/%<>=!&|^~?.]+ (?:infix|prefix|postfix)\()")
OPERATOR = re.compile(r"[-!%&*+/<=>^|~?.]+ (?:infix|prefix|postfix)")
ACCESSOR = re.compile(r"\.(getter|setter|modify2?|read2?|unsafeMutableAddressor|unsafeAddressor)$")
def is_module(m): return not re.fullmatch(r"[A-Z]\d*|Any|AnyObject|Self", m)   # all but a generic parameter (A, B1) and these three
def balanced(d, i):
    pairs, stack = {"(": ")", "<": ">", "[": "]"}, []
    for j in range(i, len(d)):
        if d[j] == ">" and d[j - 1] == "-": continue
        if d[j] in pairs: stack.append(pairs[d[j]])
        elif stack and d[j] == stack[-1]:
            stack.pop()
            if not stack: return j + 1
    return len(d)
@functools.lru_cache(maxsize=None)
def members(d):
    """(module, name) of every outside name a demangled symbol holds, arguments included."""
    out, i = [], 0
    while m := HEAD.search(d, i):
        j = path_end = m.end()
        while True:
            while j < len(d) and (d[j].isalnum() or d[j] in "_."): j += 1
            if d[j - 1] == "." and (op := OPERATOR.match(d, j)): j = op.end()
            if path_end == m.end(): path_end = j
            if d[j:j + 1] == "<": j = balanced(d, j)
            if d[j:j + 1] == "." and d[j - 1] == ">": j += 1; continue     # Swift.Task< where A == ()>.sleep(...)
            if d[j:j + 1] == "(": j = balanced(d, j)
            break
        name = ACCESSOR.sub("", re.sub(r"\b__(?:shared|owned) ", "", d[m.start():j]))
        if d[max(0, m.start() - 7):m.start()] == "static ": name = "static " + name
        if is_module(m[1] or m[2]): out.append((m[1] or m[2], canonical(name, d[j:] if d.startswith((" : ", " -> "), j) else "")))   # its type or result
        i = path_end
    return out
def canonical(raw, result=""):
    """A Swift, SwiftUI or Foundation name without its types: `SwiftUI.View.frame(width:height:alignment:)`. A foreign type in a SwiftUI
    member's arguments, result or property type stays, in braces: a gesture's `time` is a wall-clock Date. Every other
    module's name is kept whole."""
    s = raw.removeprefix("static "); ext = re.match(r"\(extension in (\w+)\):", s); s = s[ext.end():] if ext else s
    fam = FAMILY.get(s.split(".", 1)[0])
    if not fam or (ext and ext[1] not in FAMILY): return raw
    fam = FAMILY[ext[1]] if ext else fam                                  # what SwiftUI adds to an array is SwiftUI's
    static = "static " if fam == "Foundation" and raw.startswith("static ") else ""   # Date's own timeIntervalSinceReferenceDate is now, a date's is its value
    path, args, i = "", None, 0                                          # type arguments are left out: they are names of their own
    while i < len(s):
        if s[i] == "<" and (s[i - 1].isalnum() or s[i - 1] == "_"): i = balanced(s, i); continue
        if s[i] == "(": args = s[i + 1:balanced(s, i) - 1]; result = args + " " + result; break
        path += s[i]; i += 1
    path = re.sub(r"^\w+\.(.*\.)?(?:%s)\." % "|".join(FAMILY), fam + ".", path) if re.search(r"\.(?:%s)\." % "|".join(FAMILY), path) else fam + path[path.index("."):]
    labels, start, j = [], 0, 0
    while args is not None and j <= len(args):
        if j == len(args) or args[j] == ",":
            if args: l = re.match(r"\s*(\w+)(?: \w+)?: ", args[start:j]); labels.append(l[1] if l else "_")
            start = j + 1
        elif args[j] in "(<[": j = balanced(args, j); continue
        j += 1
    foreign = sorted({m[1] + "." + m[2] for m in re.finditer(r"(?<![\w.])([A-Za-z_]\w*)\.([A-Z_]\w*)", result)
                      if fam == "SwiftUI" and is_module(m[1]) and (m[1] == "Foundation" or m[1] not in FAMILY) and m[1] not in OURS and m[1] != "Builtin" and m[2] not in PLAIN})
    return static + path + ("" if args is None else "(" + "".join(l + ":" for l in labels) + ")") + (" {" + ", ".join(foreign) + "}" if foreign else "")

MATHS = {f"C._{n}" for n in "sin cos tan asin acos atan atan2 sinh cosh tanh exp exp2 log log2 log10 pow sqrt cbrt hypot floor ceil round rint trunc fmod remainder fabs".split()}
RUNTIME_OK = rel("runtime_c_reviewed.txt")
def names(o, klass, target):
    """Every outside name of one object. Own layer: the class's own targets in core; in ui all of ours but the Device layer;
    in device and the root all of ours. A view's object also gives up each port it names, alone or in a signature: asking the outside
    world is a store's job (LayerRules refuses the word in a view's source, which holds where a call leaves no name)."""
    syms, dem = _READ[o]; c = TARGETS[target][0]; dem = [d.replace("__C.NSDecimal", "Foundation.Decimal") for d in dem]   # Decimal is a C type
    own = {"Builtin"} | (set(CLASSES["core"]["Domain"]) if c == "core" else OURS - {t for t in TARGETS if c == "ui" and TARGETS[t][0] == "device"})
    out = {n for d in dem for mod, n in members(d) if mod not in own} | ({p for d in dem for p in PORT.findall(d)} if c == "ui" else set())
    out |= {w for d in dem for w in WORDS_T.findall(d)} if c == "device" else set()   # an adapter that names the copy table words for the rider
    out |= {m for d in dem for m in re.findall(r"Foundation\.\w+ : Swift\.Decodable", d)}   # a zone, locale or calendar decoded may be the phone's
    for s in syms:
        if s.startswith("_$s"): continue
        if s.startswith(("_OBJC_CLASS_$_", "_OBJC_METACLASS_$_")): out.add("objc." + s.split("$_", 1)[1])
        elif s not in RUNTIME_OK and not re.match(r"_(?:swift|objc)_(?:bridgeObject)?(?:[Rr]etain|[Rr]elease)(?:_x\d+|_n)$", s) and "C." + s not in MATHS and not re.match(r"__swift_FORCE_LOAD_\$_swift\w+$", s): out.add("C." + s)   # FORCE_LOAD: the linker's note of an import, no code; what is used of the module has its own symbol
    return {n for n in out if not n.startswith("objc._TtCs12_SwiftObject")}

# --- which SDK framework defines a name (device class) -------------------------------------------------------------------
UI_FRAMEWORKS = ("UIKit", "SwiftUI", "SwiftUICore", "WidgetKit", "QuartzCore", "WatchKit")
def sdk_of(o): return next((k for k in ("iphonesimulator", "iphoneos", "watchsimulator", "watchos") if "-" + k in str(o)), "macosx")
@functools.lru_cache(maxsize=None)
def ui_declared(sdk):
    """(C, Objective-C type and class names that are UI, C symbols UI frameworks export), read from the SDK."""
    fw = pathlib.Path(subprocess.run(["xcrun", "--sdk", sdk, "--show-sdk-path"], capture_output=True, text=True).stdout.strip()) / "System/Library/Frameworks"
    parent, ui, exports = {}, set(), set()
    for h in fw.glob("*.framework/Headers/**/*.h"):
        t = h.read_text(errors="replace")
        classes = re.findall(r"@interface\s+(\w+)\s*(?:<[^>]*>)?\s*:\s*(\w+)", t)
        for c, p in classes: parent.setdefault(c, set()).add(p)            # two, where a header serves UIKit and AppKit
        if re.search(r"#\s*import <(?:%s)/" % "|".join(UI_FRAMEWORKS), t): ui |= {c for c, _ in classes}   # written against UIKit
        if h.relative_to(fw).parts[0].split(".")[0] in UI_FRAMEWORKS:
            ui |= set(re.findall(r"@(?:interface|protocol)\s+(\w+)\s*(?:<[^>]*>\s*)?(?::|<|\n|NS_|API_|UI)", t))
            ui |= set(re.findall(r"\b(?:NS|CF)_(?:CLOSED_|ERROR_)?(?:ENUM|OPTIONS)\s*\(\s*\w+\s*,\s*(\w+)", t)) | set(re.findall(r"\btypedef\b[^;{}]*?\b(\w+)\s*(?:NS_\w+(?:\([^)]*\))?\s*)*;", t)) | set(re.findall(r"^\}\s*(\w+)\s*(?:API_\w+\([^;]*\))?;", t, re.M))
    for f in UI_FRAMEWORKS:
        tbd = fw / f"{f}.framework/{f}.tbd"
        if tbd.exists(): exports |= set(re.findall(r"(?<![\w$])(_[A-Za-z]\w*)\b", tbd.read_text()))
    def is_ui(c, seen=()): return c in ui or (c in parent and c not in seen and any(is_ui(p, seen + (c,)) for p in parent[c]))
    return {c for c in set(parent) | ui if is_ui(c)}, exports
def is_ui_name(n, sdk):
    head = re.match(r"(?:static )?(?:\(extension in (\w+)\):)?(\w+)\.(\w*)", n); types, exports = ui_declared(sdk)
    if {head[1], head[2]} & set(UI_FRAMEWORKS) or any((h or "").endswith("_SwiftUI") for h in (head[1], head[2])): return True
    if head[2] in ("objc", "__C"): return head[3] in types
    return head[2] == "C" and not n.startswith("C._objc_msgSend$") and n[2:] in exports

# --- reading the objects -------------------------------------------------------------------------------------------------
_READ, _CACHE_FILES = {}, {}
def _cache_for(o):   # one cache per build folder, next to Intermediates.noindex: an unchanged object is read once per build
    f = next((p for p in o.parents if p.name == "Intermediates.noindex"), o.parent).parent / "closed_world_cache.json"
    if f not in _CACHE_FILES:
        try: _CACHE_FILES[f] = json.loads(f.read_text())
        except Exception: _CACHE_FILES[f] = {}
    return _CACHE_FILES[f]
def _key(o): st = o.stat(); return f"{st.st_size}:{st.st_mtime_ns}"
def read_all(objs):
    for o in objs:
        e = _cache_for(o).get(str(o))
        if e and e[0] == _key(o): _READ[o] = (e[1], e[2])
    objs = [o for o in objs if o not in _READ]
    if not objs: return
    syms = {str(o): [] for o in objs}   # one `nm` per 200 objects, one demangler call for all of them
    for i in range(0, len(objs), 200):
        for l in subprocess.run(["nm", "-u", "-A"] + [str(o) for o in objs[i:i + 200]], capture_output=True, text=True).stdout.splitlines():
            f, _, sym = l.rpartition(": ")
            if f in syms and sym.split(): syms[f].append(sym.split()[-1])
    sw = sorted({s for v in syms.values() for s in v if s.startswith("_$s")})
    dem = subprocess.run(["xcrun", "swift-demangle", "--compact"], input="\n".join(s[1:] for s in sw), capture_output=True, text=True).stdout.splitlines()
    if len(dem) != len(sw): raise SystemExit(f"CHECK_ERROR demangler returned {len(dem)} lines for {len(sw)} symbols")
    dm = dict(zip(sw, dem))
    for o in objs:
        _READ[o] = (syms[str(o)], [dm[s] for s in syms[str(o)] if s.startswith("_$s")]); _cache_for(o)[str(o)] = [_key(o), *_READ[o]]
    for f, d in _CACHE_FILES.items():
        tmp = f.with_suffix(f".{os.getpid()}.tmp"); tmp.write_text(json.dumps(d)); os.replace(tmp, f)
@functools.lru_cache(maxsize=None)
def objects(build):
    """{target: objects} by the innermost `*.build` folder. `Binary/<Target>.o` is Xcode's `ld -r` of objects already read."""
    out = {}
    for o in sorted(pathlib.Path(build).rglob("*.o")):
        inner = [p[:-6] for p in o.relative_to(build).parts[:-1] if p.endswith(".build")]
        if inner and o.parent.name != "Binary": out.setdefault(re.sub(r"-t$", "", inner[-1]), []).append(o)
    return out

def verdict(klass, where, n, listed, sdk):
    """Admitted? by a rule, a whole-class line, or this object's own line. The one place a name is judged."""
    if klass == "device" and words(n): return False                     # the rider's words are Application's: no line admits them here
    if klass == "device" and not is_ui_name(n, sdk): return True
    if klass != "device" and ruled(n, klass): return True
    return ((n in listed or n.startswith(tuple(l[:-1] for l in listed if l.endswith("*")) or ("\0",))) and not excluded(n, klass)) or any(covers(l, n) for l in SCOPED.get(where, ()))

def placement(build):
    bad = 0; per = objects(build)
    for t, objs in sorted(per.items()):
        c, stems = TARGETS.get(t, (None,))[0], sorted({o.stem for o in objs})
        if c is None: print(f"CHECK_ERROR placement: target {t} has no class in targets.txt ({len(stems)} objects: {', '.join(stems[:3])})"); bad += 1
        elif c == "test": print(f"NOT ALLOWED placement: test target {t} in an app build"); bad += 1
        elif c == "shell" and len(stems) != 1: print(f"NOT ALLOWED placement: shell {t} holds {len(stems)} source objects ({', '.join(stems)}); a shell is one @main file"); bad += 1
    print(f"PLACEMENT: {len(per)} targets, {sum(len({o.stem for o in v}) for v in per.values())} objects"); print("PLACEMENT " + ("FAIL" if bad else "PASS")); return bad
def check(build, klass):
    bad, report, listed = 0, [], rel(LISTS[klass])
    if record_stamp() != sdk_stamp(): print(f"CHECK_ERROR {RECORD_FILE} is for {record_stamp()}, this Mac has {sdk_stamp()}: run closed_world.py --sdk-record and review its NEW names"); bad += 1
    for n in sorted(listed): 
        if klass != "device" and excluded(n, klass): print(f"CHECK_ERROR {klass} list: excluded name on the whole-class list: {n} (use scoped_exceptions.txt)"); bad += 1
    for fam, words in RULES[klass].items():
        for w in sorted(words):
            if w[0] not in "!=" and excluded(f"{fam}.{w.strip('+')}", klass): print(f"CHECK_ERROR {klass} rule: excluded name in library_rules.txt: {fam}.{w}"); bad += 1
    for group, targets in CLASSES[klass].items():
        mine = {t: objects(build).get(t, []) for t in targets}; objs = [(t, o) for t, v in mine.items() for o in v]; n_bad, seen = 0, set()
        if not objs: print(f"CHECK_ERROR {klass}/{group}: no objects in this build"); bad += 1; continue
        if klass == "core" and any(o.stem == "resource_bundle_accessor" for _, o in objs): print("NOT ALLOWED in CORE: a resource bundle (resource_bundle_accessor): CORE ships no resources"); bad += 1
        read_all([o for _, o in objs])
        for t, o in objs:
            ns = names(o, klass, t); seen |= ns
            for n in sorted(ns):
                if not verdict(klass, f"{t}/{o.stem}", n, listed, sdk_of(o)): print(f"NOT ALLOWED in {klass.upper()} {t}/{o.stem}: {n}"); n_bad += 1
        bad += n_bad; report.append(f"{klass.upper()} {group}: {len(objs)} objects, {len(seen)} outside names, {n_bad} not allowed (missing targets: {[t for t, v in mine.items() if not v] or 'none'})")
    print("\n".join(report)); print(f"{klass.upper()} CLOSED WORLD " + ("FAIL" if bad else "PASS")); return bad

def used_names(builds):
    """{class: {(where, name, sdk)}} over several builds."""
    out = {k: set() for k in CLASSES}
    for b in builds:
        for k in CLASSES:
            objs = [(t, o) for ts in CLASSES[k].values() for t in ts for o in objects(b).get(t, [])]; read_all([o for _, o in objs])
            out[k] |= {(f"{t}/{o.stem}", n, sdk_of(o)) for t, o in objs for n in names(o, k, t)}
    return out
def stale(used):
    here = {}
    for k in CLASSES:
        for w, n, _ in used[k]: here.setdefault(w, set()).add(n)
    return [(w, l) for w, ls in sorted(SCOPED.items()) for l in sorted(ls) if not any(covers(l, n) for n in here.get(w, ()))]
def regen(builds, add):
    """Give it every build of record at once: a name only a missing build uses would be pruned. Takes out member lines no
    object uses or that a rule or a scoped line must carry (a pattern `X*` is written by hand and stays), and stale scoped
    names. Prints each name nothing admits as NEW, for review; --add also writes those that are not device work to the
    member list. The diff is what the code owner reads."""
    used = used_names(builds); gone = stale(used)
    for k, f in LISTS.items():
        here = {n for _, n, _ in used[k]}; listed = rel(f); new = {}
        for w, n, sdk in used[k]:
            if not verdict(k, w, n, listed, sdk): new.setdefault(n, set()).add(w)
        for n, ws in sorted(new.items()):
            dev = k == "device" or excluded(n, k)
            print(f"NEW {k} {n}  <- {', '.join(sorted(ws)[:None if dev else 6])}{f' +{len(ws) - 6}' if not dev and len(ws) > 6 else ''}" + (("  [the rider's words: word it in Application, pass the String]" if k == "device" and words(n) else "  [needs a scoped line or a device_ui line with its reason]") if dev else ""))
        keep = [l for l in (HERE / f).read_text().splitlines() if l.startswith("#") or l.endswith("*") or (l.split(" #", 1)[0].strip() in here and (k == "device" or not (ruled(l.strip(), k) or excluded(l.strip(), k))))]
        fresh = sorted(n for n in new if k != "device" and not excluded(n, k)) if add else []
        (HERE / f).write_text("\n".join(keep + fresh) + "\n"); print(f"{f}: {len(listed) - sum(not l.startswith('#') for l in keep)} pruned, {len(fresh)} added, {len(new)} new")
    f, out = HERE / "scoped_exceptions.txt", []
    for l in f.read_text().splitlines():
        if not l.startswith("#"):
            body, _, why = l.partition(" #"); w, ns = body.split(None, 1); ns = [n for n in ns.strip().split(" ; ") if (w, n) not in gone]
            if not ns: continue
            l = f"{w} {' ; '.join(ns)} #{why}"
        out.append(l)
    f.write_text("\n".join(out) + "\n"); print(f"scoped_exceptions.txt: {len(gone)} names pruned")

if __name__ == "__main__":
    a = sys.argv[1:]
    if a[0] == "--regen": regen([x for x in a[1:] if x != "--add"], "--add" in a); sys.exit(0)
    if a[0] == "--sdk-record": sys.exit(sdk_record("--write" in a))
    if a[0] == "--stale":
        gone = stale(used_names(a[1:]))
        for w, l in gone: print(f"STALE scoped line: {w} {l} (no checked build uses it there)")
        print("SCOPED " + (f"FAIL: {len(gone)}" if gone else "PASS")); sys.exit(1 if gone else 0)
    sys.exit(1 if (placement(a[0]) if a[1] == "placement" else check(a[0], a[1])) else 0)
