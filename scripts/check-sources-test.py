"""Proves that check-sources.py refuses what it says it refuses. Works on a copy; changes nothing here.
Usage: python3 -I scripts/check-sources-test.py"""
import json, pathlib, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent

def replace(old, new): return lambda text: text.replace(old, new, 1)
def manifest(change):
    def edit(text): data = json.loads(text); change(data); return json.dumps(data)
    return edit
def steps(step): return manifest(lambda recipe: recipe["steps"].append(step))
def lock(change): return "dependencies.lock.json", manifest(change)

OTHER = "0" * 64
DXMT = "89e731b81cc1ef741accb2e707159f121ed822a083f14f16da445cd8dbbf4703"
STEAM = "7d3654531c32d941b8cae81c4137fc542172bfa9635f169cb392f245a0a12bcb"
DXMT081 = "476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3"
DXMT081_D3D11 = "f7a88e0c970063bc5919966e6831ae24a000242c0e4591a2770a07c69ae72dbe"
EXTRA = {"type": "installer", "url": "https://example.com/a.exe", "sha256": OTHER, "arguments": [], "label": "a"}
# What is changed, how, and the words the refusal must contain. A function edits the file; bytes replace or create it; None deletes it.
CASES = [
    ("Resources/engine-manifest.json", replace(DXMT, OTHER), "differs from the lock: download engine-manifest.json/components/dxmt"),
    ("Resources/engine-manifest.json", replace("/WS12Wine", "/Other"), "differs from the lock: download engine-manifest.json/components/wine"),
    ("Resources/engine-manifest.json", manifest(lambda m: m["components"].update(new={"url": "https://example.com/x", "sha256": OTHER})), "not in the lock: download engine-manifest.json/components/new"),
    ("Resources/engine-manifest.json", manifest(lambda m: m["components"].pop("audiobuf")), "in the lock but not used: download engine-manifest.json/components/audiobuf"),
    ("Resources/engine-manifest.json", manifest(lambda m: m["components"]["dxmt"].update(size=1)), "differs from the lock: size of"),
    ("Resources/engine-manifest.json", replace("r30 (2026-11-14)", "r30"), "differs from the lock: file engine-manifest.json"),
    ("Resources/steam.json", replace(STEAM, OTHER), "differs from the lock: download steam.json"),
    ("Resources/steam.json", replace(f'"{STEAM}"', "null"), "no SHA-256: steam.json"),
    ("Resources/steam.json", replace("https://cdn", "http://cdn"), "not https: steam.json"),
    ("Resources/portal-1.json", steps(EXTRA), "not in the lock: download portal-1.json"),
    ("Resources/portal-1.json", steps({"type": "winetricks", "verbs": ["corefonts"]}), "winetricks step"),
    ("Resources/portal-1.json", steps({"type": "note", "text": "x"}), "differs from the lock: data set *.json"),
    ("Resources/new-game.json", b"{}", "differs from the lock: data set *.json"),
    ("Resources/db-games/counter-strike-2.json", None, "differs from the lock: data set db-games"),
    ("Resources/engines/other.json", b"{}", "not in the lock: file engines/other.json"),
    ("Resources/tools/new.sh", b"#!/bin/sh\n", "not in the lock: file tools/new.sh"),
    ("Resources/tools/steam-pin.exe", lambda data: data[:-1] + bytes([data[-1] ^ 1]), "differs from the lock: file tools/steam-pin.exe"),
    ("Resources/tools/steam-pin.exe", lambda data: data.replace(b"go1.24.5", b"go1.99.9"), "was not built with Go"),
    ("Resources/tools/steam-pin.exe", lambda data: data + b"\ndep\tgithub.com/a/b", "holds a Go module"),
    ("Resources/tools/steam-pin.exe", None, "in the lock but not used: file tools/steam-pin.exe"),
    ("Resources/tools/steam-pin.exe", b"\xcf\xfa\xed\xfe", "a Mac program"),
    ("Sources/LanternCore/New.swift", b'let a = "https://example.com/tool.zip"', "not in the lock: Sources/LanternCore/New.swift https"),
    ("Sources/LanternCore/New.swift", f'let a = "{OTHER}"'.encode(), "not in the lock: Sources/LanternCore/New.swift fingerprint"),
    ("Sources/LanternCore/NewerDXMT.swift", replace(DXMT081, OTHER), "not in the lock: Sources/LanternCore/NewerDXMT.swift fingerprint"),
    ("Sources/LanternCore/NewerDXMT.swift", replace("download/v0.81/", "download/v0.82/"), "not in the lock: Sources/LanternCore/NewerDXMT.swift https"),
    ("Sources/LanternCore/NewerDXMT.swift", replace("35092578", "35092579"), "differs from the lock: size in Sources/LanternCore/NewerDXMT.swift"),
    ("Sources/LanternCore/NewerDXMT.swift", replace(DXMT081_D3D11, OTHER), "differs from the lock: Sources/LanternCore/NewerDXMT.swift file x86_64-windows/d3d11.dll"),
    ("Sources/LanternCore/NewerDXMT.swift", replace('"i386-windows/dxgi.dll"', '"i386-windows/other.dll"'), "differs from the lock: Sources/LanternCore/NewerDXMT.swift file i386-windows/dxgi.dll"),
    ("Sources/LanternCore/New.swift", b"let a = WinetricksWine()", "uses WinetricksWine"),
    ("Sources/HighballKit/New.swift", b'let a = "https://example.com/tool.dmg"', "not in the lock: Sources/HighballKit/New.swift https"),
    ("helpers/tool", b"\xcf\xfa\xed\xfe0000", "program or archive helpers/tool"),
    ("docs/files.zip", b"PK\x03\x040000", "program or archive docs/files.zip"),
    ("Package.swift", replace("targets: [", 'dependencies: [.package(url: "https://github.com/a/b", from: "1.0.0")],\n    targets: ['), "external package in Package.swift"),
    ("Package.swift", replace("targets: [", 'targets: [\n        .binaryTarget(name: "x", path: "x.xcframework"),'), "external package in Package.swift"),
    ("Sources/local/files.zip", b"PK\x03\x040000", "program or archive Sources/local/files.zip"),
    ("Package.swift", replace("targets: [", 'targets: [\n        .target(name: "x", path: "local/x"),'), "builds from /local"),
    ("Package.resolved", b"{}", "packages from outside: Package.resolved"),
    ("helpers/steam-pin/go.mod", lambda text: text + "\nrequire golang.org/x/sys v0.1.0\n", "external module in helpers/steam-pin/go.mod"),
    ("helpers/steam-pin/go.sum", b"", "packages from outside: helpers/steam-pin/go.sum"),
    (*lock(lambda l: l["downloads"].append({"name": "x", "version": "1", "licence": "MIT", "url": "https://example.com/x", "sha256": OTHER, "size": 1, "where": ["steam.json/steps/9"]})), "in the lock but not used: download steam.json/steps/9"),
    (*lock(lambda l: l["bundled"].append({"path": "tools/gone", "sha256": OTHER, "size": 1})), "in the lock but not used: file tools/gone"),
    (*lock(lambda l: l["downloads"][0].pop("version")), "no version or licence"),
]

def check(copy, resources):
    run = subprocess.run([sys.executable, "-I", str(copy / "scripts/check-sources.py"), str(resources)], capture_output=True, text=True)
    return run.returncode, run.stdout + run.stderr

failed = 0
with tempfile.TemporaryDirectory() as folder:
    copy, app = pathlib.Path(folder) / "tree", pathlib.Path(folder) / "app"
    shutil.copytree(ROOT, copy, ignore=lambda _, names: [n for n in names if n in (".git", "local") or n.startswith(".build")])
    shutil.copytree(copy / "Resources", app)
    for name in ("LICENSE", "THIRD_PARTY.md"): shutil.copy(copy / name, app)

    def case(title, file, change, resources, words):
        global failed
        before = file.read_bytes() if file.exists() else None
        if change is None: file.unlink()
        else:
            if isinstance(change, bytes): after = change
            elif file.suffix == ".exe": after = change(before)
            else: after = change(before.decode()).encode()
            assert after != before, f"{title}: this case changes nothing"
            file.parent.mkdir(exist_ok=True); file.write_bytes(after)
        code, out = check(copy, resources)
        if before is None: file.unlink()
        else: file.write_bytes(before)
        if file.parent.exists() and not any(file.parent.iterdir()): file.parent.rmdir()
        fine = code == 1 and words in out and "Traceback" not in out
        failed += not fine
        print(f"  {'refused' if fine else 'NOT REFUSED'}: {title}: {words}" + ("" if fine else "\n" + out))

    for title, where in (("the untouched tree", copy / "Resources"), ("an untouched app", app)):
        code, out = check(copy, where)
        failed += code != 0
        print(f"  {'accepted' if code == 0 else 'NOT ACCEPTED'}: {title}" + ("" if code == 0 else "\n" + out))
    for name, change, words in CASES: case(name, copy / name, change, copy / "Resources", words)
    # The same script on a built app.
    case("app: steam-pin.exe", app / "tools/steam-pin.exe", lambda data: data + b"0", app, "differs from the lock: file tools/steam-pin.exe")
    case("app: a new file", app / "tools/new", b"0", app, "not in the lock: file tools/new")
    case("app: LICENSE", app / "LICENSE", b"0", app, "differs from the source tree: LICENSE")
    code, out = check(copy, copy / "Resources")
    failed += code != 0   # every case was put back
print(f"  {len(CASES) + 3} refusals tried, {failed} wrong")
sys.exit(1 if failed else 0)
