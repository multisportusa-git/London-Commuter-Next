# mkcorpus.py <v4 tree> <out dir>: the replay corpus of the parity walk, from v4's own recorded fixtures (0 network, 0 tokens).
# West Ham hub (tube, DLR, rail), Charlton rail + buses, a journey, line sequences, fares, disruptions. Both apps read the same files.
import json, pathlib, re, sys, datetime as dt
v4, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]); out.mkdir(parents=True, exist_ok=True)
fx = v4/"ios/CommuterKit/Tests/CommuterCoreTests/Fixtures"; B = fx/"broker"
J = lambda p: json.loads(pathlib.Path(p).read_text())
T0 = dt.datetime(2026,10,12,7,0,tzinfo=dt.timezone.utc)
ISO = re.compile(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$")
def shift(x, d):  # move every UTC stamp by d
    if isinstance(x, dict): return {k: shift(v, d) for k, v in x.items()}
    if isinstance(x, list): return [shift(v, d) for v in x]
    if isinstance(x, str) and ISO.match(x):
        return (dt.datetime.fromisoformat(x.replace("Z","+00:00"))+d).strftime("%Y-%m-%dT%H:%M:%SZ")
    return x
rec = []
add = lambda path, body, **k: rec.append({"path": path, "body": body, **k})
ctn = v4/"docs/qa/replay-rail-board-ctn"
for f in ("board","calls","lines-status","stations"):
    b = J(ctn/f"{f}.json"); rec += b if isinstance(b, list) else [b]
board = next(r["body"] for r in rec if r["path"] == "/v1/stations/CTN/board")
add("/v1/stations/CTN/arrivals", board["rows"])
hub = J(B/"board-hub.json")
hub = shift(hub, T0 - dt.datetime.fromisoformat(hub["generatedAt"].replace("Z","+00:00")))
for i in ("HUBWHM",): add(f"/v1/stations/{i}/board", hub); add(f"/v1/stations/{i}/arrivals", hub["rows"])
bus = J(B/"board-bus.json"); add("/v1/stations/490000159B/board", bus); add("/v1/stations/490000159B/arrivals", bus["rows"])
add("/v1/stations/CTN/disruptions", J(B/"disruptions-rail.json")); add("/v1/stations/HUBWHM/disruptions", J(B/"disruptions-tfl.json"))
add("/v1/stations/490000159B/disruptions", [])
add("/v1/journey", J(B/"journey.json")); add("/v1/fare", J(B/"fare.json"))
add("/v1/lines/422/sequence", J(B/"line-sequence.json")); add("/v1/vehicles/LJ15JWK/calls", J(B/"vehicle-calls.json"))
legs = {l["lineId"]: l for l in J(fx/"live-journey-2026-10-14.json")["legs"]}
for line, stop in (("jubilee","940GZZLUWHM"),("dlr","940GZZDLWHM")):
    st = legs[line]["stations"]; idx = next((i for i, s in enumerate(st) if s["id"] == stop), 0)
    add(f"/v1/lines/{line}/sequence", {"lineId": line, "lineName": {"jubilee":"Jubilee","dlr":"DLR"}[line], "direction": f'{st[0]["name"]} - {st[-1]["name"]}',
        "stations": [dict(s, chainage=i*1000) for i, s in enumerate(st)], "stationIndex": idx, "path": [[s["lat"], s["lon"]] for s in st]})
(out/"walk.json").write_text(json.dumps(rec, indent=1)); (out/"replay.json").write_text('{"recordedAt": "2026-10-12T08:00:00+01:00"}')
print(len(rec), "recordings:", sorted({r["path"] for r in rec}))
