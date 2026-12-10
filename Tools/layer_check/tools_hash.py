#!/usr/bin/env python3
"""tools_hash.py [--write]: one sha256 over everything that decides a layer verdict: the checker, its tables and lists,
LayerRules' sources and checks.sh (not build folders, not the stamp). The probe runner writes it to PROBES_PASS when every
probe holds; checks.sh refuses PASS while the current hash differs: a checker or list change counts only after the probes
have run on it (10 Dec: R-INT rewrote the checker without the probes and lost four v2.6 guards)."""
import hashlib, pathlib, sys
TOOLS = pathlib.Path(__file__).resolve().parent.parent
def files():
    out = [p for p in (TOOLS / "layer_check").iterdir() if p.is_file() and p.suffix in (".py", ".txt") and p.name != "PROBES_PASS"]
    out += [TOOLS / "LayerRules/Package.swift", TOOLS / "checks.sh"]
    out += [p for p in (TOOLS / "LayerRules").rglob("*.swift") if ".build" not in p.parts and p.name != "Package.swift"]
    return sorted(out)
def digest():
    h = hashlib.sha256()
    for p in files():
        h.update(str(p.relative_to(TOOLS)).encode() + b"\0" + p.read_bytes() + b"\0")
    return h.hexdigest()
if __name__ == "__main__":
    d = digest()
    if "--write" in sys.argv: (TOOLS / "layer_check/PROBES_PASS").write_text(d + "\n")
    print(d)
