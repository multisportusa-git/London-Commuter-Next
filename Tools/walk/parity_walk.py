# The picture walk: run by hand before each release and after a change that redraws a screen (docs: CLAUDE.md), not by CI: it needs v4's app.
# parity_walk.py <sim UDID> <v4.app> <port.app> <corpus, e.g. Tools/walk/corpus> <out dir> [--v4 | --port] [shot name prefix ...]
# A new simulator each time, deleted after; v4.app is built from the v4 tree (0ffaa9e), port.app by Tools/ci.sh layers. Needs Pillow.
# --v4: take only v4's pictures. --port: take the port's pictures only and compare them with the v4 pictures already in <out dir> (a re-run on a new build; v4's
# date line is the day its pictures were taken).
# The parity walk: each shot launches v4, then the port, in the same stored state, on the same replay and app clock, and takes
# the picture when the app has drawn (not one flat colour) and three frames over 5 s agree within 0.3 % (ages tick); a shot that
# does not settle in 60 s is reported, never compared as if it had. Then compares them.
# What is compared: the picture below the status strip (the top 160 rows are cut off), and "diff" counts a pixel only when its difference, as
# grey, is above 24 of 255: diff 0.00% is not "identical". "any" counts the pixels below the strip that differ at all, in any colour, and
# "max" is the greatest difference of one colour (of 255); any 0 is identical byte for byte below the strip, and the last line counts those.
# The port is launched owning Plus (goal 3: Traveler, Wayfinder and Grid are paid) unless a shot says what it owns; a "port_" shot
# has no v4 side: it is taken and not compared. The rider's home, work, routes, station and look are written as stored preferences, as on an upgraded phone. 0 tokens.
import datetime, io, json, os, pathlib, plistlib, subprocess, sys, time
from PIL import Image, ImageChops
DEV, V4, PORT, CORPUS, OUT = sys.argv[1], *[str(pathlib.Path(a).resolve()) for a in sys.argv[2:6]]
only = [a for a in sys.argv[6:] if not a.startswith("--")]; SIDES = [s for s in ("v4","port") if f"--{s}" in sys.argv] or ["v4","port"]
OUT = pathlib.Path(OUT)
def sim(*a, **k): return subprocess.run(["xcrun","simctl",*map(str,a)], capture_output=True, **k)
CTN = {"id":"CTN","name":"Charlton","modes":["national-rail"],"lat":51.48681,"lon":0.03126}
LBG = {"id":"LBG","name":"London Bridge","modes":["national-rail"],"lat":51.50502,"lon":-0.08609}
WHM = {"id":"HUBWHM","name":"West Ham","modes":["tube","dlr","national-rail"],"lat":51.52789,"lon":0.00414}
leg = lambda a,b,i: {"legs":[{"id":i,"from":a,"to":b,"mode":"national-rail","line":"Southeastern"}]}
RIDER = {"commute.home":json.dumps(CTN),"commute.work":json.dumps(LBG),
         "commute.morningRoute":json.dumps(leg(CTN,LBG,"11111111-1111-1111-1111-111111111111")),
         "commute.eveningRoute":json.dumps(leg(LBG,CTN,"22222222-2222-2222-2222-222222222222"))}
def at(s): return {"lastStation.id":s["id"],"lastStation.name":s["name"],"lastStation.lat":s["lat"],"lastStation.lon":s["lon"]}
SHOTS = []
def shot(n, prefs, *args): SHOTS.append((n, prefs, args))
look = lambda t, h: {"labs.look.v1": {"template": t, "theme": h}}
# JB's scope (J20): templates Line and Traveler, themes Wayfinder, Convoy and Grid; every data tab with departures on it
for t in ("line","traveler"):
    for h in ("wayfinder","convoy","grid"):
        P, NOHOME, n = {**RIDER, **look(t,h)}, {**at(WHM), **look(t,h)}, f"{t}_{h}"   # a set-up commute moves the board to its own station
        shot(f"{n}_board_hub", NOHOME, "-qaTab","board"); shot(f"{n}_board_rail", P, "-qaTab","board")
        shot(f"{n}_commute", P, "-qaTab","toWork"); shot(f"{n}_nearby", P, "-qaTab","nearby")
    P0 = {**RIDER, **look(t,"wayfinder")}
    for ph in ("planned","walking","atStop","boarding","onBoard","alighting","interchange","arrived"): shot(f"{t}_trip_{ph}", P0, "-qaTripPhase",ph)
    shot(f"{t}_trip_map", P0, "-qaTripPhase","onBoard","-qaTripMap")
    shot(f"{t}_night_board", P0, "-qaTab","board","-qaColorScheme","dark")
for r in ("look","appearance","boards","maps","modes","commute","landing","tabBar","about"): shot(f"set_{r}", P0, "-qaTab","settings","-qaSettings",r)
shot("settings", P0, "-qaTab","settings"); shot("planner", P0, "-qaTab","planner"); shot("landing", P0, "-qaLanding")
# Home and Work saved before search carried coordinates: no lat/lon, or 0/0
for n, f in (("nocoord", lambda s: {k: v for k, v in s.items() if k not in ("lat","lon")}), ("zerocoord", lambda s: {**s, "lat":0, "lon":0})):
    H, W = f(CTN), f(LBG); N = {"commute.home":json.dumps(H),"commute.work":json.dumps(W),**look("line","convoy"),
        "commute.morningRoute":json.dumps(leg(H,W,"11111111-1111-1111-1111-111111111111")),"commute.eveningRoute":json.dumps(leg(W,H,"22222222-2222-2222-2222-222222222222"))}
    shot(f"{n}_commute", N, "-qaTab","toWork"); shot(f"{n}_nearby", N, "-qaTab","nearby")
    shot(f"{n}_noroute_commute", {k: v for k, v in N.items() if not k.endswith("Route")}, "-qaTab","toWork")
# Goal 3, port only: the Look page owning nothing and owning Plus; a stored paid look with nothing owned draws Line x Convoy
shot("port_look_free", {**RIDER, **look("line","convoy")}, "-qaTab","settings","-qaSettings","look","-qaOwns")
shot("port_look_plus", P0, "-qaTab","settings","-qaSettings","look")
shot("port_board_unpaid", {**RIDER, **look("traveler","grid")}, "-qaTab","board","-qaOwns")
# Board styles, the route toggles (on the rider's own route; West Ham with Stratford as the destination) and a chosen font, port only
for st in ("splitFlap","minimal","widget"): shot(f"port_style_{st}", {**at(WHM), **look("line","convoy"), "display.boardStyle.v1":st}, "-qaTab","board")
for n, f in (("on",True),("off",False)): shot(f"port_route_{n}", {**at(WHM), **look("line","convoy"), "route.destination.id":"x","route.destination.name":"Stratford",
    "board.highlightRouteBold":f,"board.dimNonRouteGray":f}, "-qaTab","board")
for t, a in (("board",("-qaTab","board")),("commute",("-qaTab","toWork")),("trip",("-qaTripPhase","onBoard"))):
    shot(f"port_font_{t}", {**RIDER, **look("traveler","grid"), "appearance.font":"serif"}, *a)
PLUS = ("-qaOwns","com.coresf.londoncommuter.next.plus")
apps, homes = {}, {}
os.environ["SIMCTL_CHILD_TZ"] = "Europe/London"   # the rider's zone; this Mac's would add v4's own D-1 times
for side, app in (("v4",V4),("port",PORT)):
    if side not in SIDES: continue
    bid = plistlib.loads((pathlib.Path(app)/"Info.plist").read_bytes())["CFBundleIdentifier"]; apps[side] = bid
    r = sim("install",DEV,app); assert r.returncode == 0, r.stderr
    sim("spawn",DEV,"defaults","delete",bid)   # the simulator's shared domain: the app must see only its own file
    homes[side] = sim("get_app_container",DEV,bid,"data").stdout.decode().strip()
    sim("privacy",DEV,"grant","location-always",bid); (OUT/side).mkdir(parents=True, exist_ok=True)
sim("location",DEV,"set","51.4868,0.0314")
# simctl takes the time as ISO with milliseconds and an offset and shows it in this Mac's zone
clock = datetime.datetime(2026,10,12,8,0).astimezone().isoformat(timespec="milliseconds")
r = sim("status_bar",DEV,"override","--time",clock,"--batteryState","charged","--batteryLevel","100","--wifiBars","3","--cellularMode","active","--cellularBars","4"); assert r.returncode == 0, r.stderr
def frame():
    f = OUT/"_f.png"; sim("io",DEV,"screenshot",f); return Image.open(io.BytesIO(f.read_bytes())).convert("RGB")
def moved(x, y):
    x, y = (i.crop((0,160,*i.size)) for i in (x, y)); d = ImageChops.difference(x, y).convert("L").point(lambda v: 255 if v > 24 else 0)
    return d.histogram()[255] / (x.size[0]*x.size[1])
def drawn(i):  # the launch screen is one flat colour
    c = i.crop((0,160,*i.size)).convert("L").histogram(); return max(c)/sum(c) < 0.98
def take(side, name, prefs, args):
    bid = apps[side]; sim("terminate",DEV,bid); p = OUT/"_prefs.plist"; p.write_bytes(plistlib.dumps(prefs))
    # the app's own preferences file: v4 seeds a QA run's Labs and Look from it, never from the simulator's shared one
    dom = homes[side]+"/Library/Preferences/"+bid; sim("spawn",DEV,"defaults","delete",dom)
    r = sim("spawn",DEV,"defaults","import",dom,p); assert r.returncode == 0, r.stderr
    a = ("-qaColorScheme","light") if "-qaColorScheme" not in args else ()
    if side == "port" and "-qaOwns" not in args: a += PLUS   # v4 does not know the argument
    r = sim("launch",DEV,bid,"-replay",CORPUS,"-now","2026-10-12T07:00:00Z",*a,*args); assert r.returncode == 0, r.stderr
    t = time.monotonic(); time.sleep(8); last, same = frame(), 0
    while same < 2 and time.monotonic()-t < 60:
        time.sleep(2.5); now = frame(); same = same+1 if moved(last, now) < 0.003 and drawn(now) else 0; last = now
    same = same == 2
    now.save(OUT/side/f"{name}.png"); sim("terminate",DEV,bid); return same
rows = []; pairs = exact = 0
for name, prefs, args in SHOTS:
    if only and not any(name.startswith(o) for o in only): continue
    ok = [take(s, name, prefs, args) for s in SIDES if s == "port" or not name.startswith("port_")]
    if name.startswith("port_") or SIDES == ["v4"]: line = f"{name:24} taken {SIDES}  settled {ok}"; print(line, flush=True); rows.append(line); continue
    a, b = (Image.open(OUT/s/f"{name}.png").convert("RGB") for s in ("v4","port")); w, h = a.size
    ca, cb = a.crop((0,160,w,h)), b.crop((0,160,w,h))
    raw = ImageChops.difference(ca,cb); r_, g_, b_ = raw.split(); most = ImageChops.lighter(ImageChops.lighter(r_, g_), b_)   # each pixel's greatest colour
    differ = w*(h-160) - most.histogram()[0]; pairs += 1; exact += differ == 0
    d = raw.convert("L").point(lambda v: 255 if v > 24 else 0); n = d.histogram()[255]
    line = f"{name:24} diff {100*n/(w*(h-160)):6.2f}%  box {d.getbbox()}  settled {ok}  any {differ}  max {most.getextrema()[1]}"; print(line, flush=True); rows.append(line)
    if n: (OUT/"diff").mkdir(exist_ok=True); Image.composite(Image.new("RGB",ca.size,(255,0,0)),ca,d).save(OUT/"diff"/f"{name}.png")
if pairs: rows.append(f"{exact} of {pairs} pairs identical byte for byte below the status strip"); print(rows[-1])
with open(OUT/"result.txt","a") as f: f.write("\n".join(rows)+"\n")
