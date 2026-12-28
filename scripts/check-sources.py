"""Fails when a third-party file is not exactly what dependencies.lock.json says, in either direction.
Usage: python3 -I scripts/check-sources.py <Resources folder>     (the source tree's, or a built app's)
The rules, and how to change the lock, are in docs/dependencies.md. scripts/check-sources-test.py proves each refusal."""
import hashlib, json, os, pathlib, re, sys
from urllib.parse import urlparse

ROOT = pathlib.Path(__file__).resolve().parent.parent
RES = pathlib.Path(sys.argv[1]).resolve()
LOCK = json.loads((ROOT / "dependencies.lock.json").read_text())
bad = []

# Programs, libraries and archives, by their first bytes.
MAGIC = [b"MZ", b"\x7fELF", b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf", b"!<arch>", b"PK\x03\x04",
         b"\x1f\x8b", b"\xfd7zXZ", b"BZh", b"7z\xbc\xaf", b"MSCF", b"\x28\xb5\x2f\xfd", b"\xd0\xcf\x11\xe0", b"xar!", b"\x00asm"]
HEX = re.compile(r"[0-9a-f]{64}")

def sha(data): return hashlib.sha256(data).hexdigest()

def compare(what, found, locked):
    """Both directions: every found thing is locked with the same values, and every locked thing is found."""
    for key in sorted(found.keys() | locked.keys()):
        if key not in locked: bad.append(f"not in the lock: {what} {key} ({found[key]})")
        elif key not in found: bad.append(f"in the lock but not used: {what} {key}")
        elif found[key] != locked[key]: bad.append(f"differs from the lock: {what} {key} is {found[key]}, locked as {locked[key]}")

def tree():
    """Every file of the source tree, without git's own folder, build output and the ignored /local folder."""
    for folder, folders, files in os.walk(ROOT):
        folders[:] = [d for d in folders if d != ".git" and not d.startswith(".build") and pathlib.Path(folder, d) != ROOT / "local"]
        for name in files: yield pathlib.Path(folder) / name

# 1. Everything that can be downloaded: any object with a "url" in a recipe or engine manifest.
found = {}
def look(node, where):
    if isinstance(node, list):
        for i, part in enumerate(node): look(part, f"{where}/{i}")
    if not isinstance(node, dict): return
    if node.get("type") == "winetricks": bad.append(f"winetricks step, whose downloads nobody has pinned: {where}")
    if "url" in node:
        url, digest = str(node["url"]), str(node.get("sha256") or "").lower()
        if urlparse(url).scheme != "https": bad.append(f"not https: {where}: {url}")
        if not HEX.fullmatch(digest): bad.append(f"no SHA-256: {where}: {url}")
        found[where] = (url, digest)
        if node.get("size") is not None and node["size"] != sizes.get(where): bad.append(f"differs from the lock: size of {where}")
    for key, part in node.items(): look(part, f"{where}/{key}")

locked, sizes = {}, {}
for item in LOCK["downloads"]:
    if not HEX.fullmatch(item["sha256"]): bad.append(f"no SHA-256 in the lock: {item['name']}")
    if not item.get("version") or not item.get("licence"): bad.append(f"no version or licence in the lock: {item['name']}")
    for where in item["where"]: locked[where] = (item["url"], item["sha256"]); sizes[where] = item["size"]
recipes = sorted(p for p in RES.glob("*.json") if p.name != "engine-manifest.json")
for file in [RES / "engine-manifest.json", *recipes]:
    try: look(json.loads(file.read_text()), file.name)
    except (OSError, ValueError) as error: bad.append(f"unreadable: {file.name}: {error}")

# The same for downloads written into the Swift code. A fingerprint there is a download too.
swift = {p.relative_to(ROOT).as_posix(): p.read_text() for p in sorted((ROOT / "Sources").rglob("*.swift"))}
for where, text in swift.items():
    mine = {pair for place, pair in locked.items() if place.split("#")[0] == where}
    # A download that is checked file by file: the code has to name the same files with the same fingerprints.
    parts, size = {}, set()
    for item in LOCK["downloads"]:
        if any(place.split("#")[0] == where for place in item["where"]): parts.update(item.get("files", {})); size.add(item["size"])
    for name, digest in parts.items():
        if not re.search(rf'"{re.escape(name)}": "{digest}"', text): bad.append(f"differs from the lock: {where} file {name}")
    for number in size:
        if not re.search(rf"\b{number}\b", text): bad.append(f"differs from the lock: size in {where}")
    urls = set(re.findall(r'https?://[^"\s]*(?:/releases/download/|\.(?:exe|msi|zip|dmg|pkg|xz|gz|tgz|7z|cab|dll|dylib)\b)[^"\s]*', text))
    for url in urls - {u for u, _ in mine}: bad.append(f"not in the lock: {where} {url}")
    for digest in {d.lower() for d in re.findall(r"\b[0-9a-fA-F]{64}\b", text)} - {d for _, d in mine} - set(parts.values()): bad.append(f"not in the lock: {where} fingerprint {digest}")
    for place, pair in locked.items():
        if place.split("#")[0] == where and pair[0] in text and pair[1] in text: found[place] = pair
compare("download", found, locked)

# The kit can run winetricks, which downloads things itself. Lantern's own code must keep having no way there.
for where, text in swift.items():
    if where.startswith("Sources/HighballKit/"): continue
    for name in LOCK["neverCalled"]:
        if re.search(rf"\b{name}\b", text): bad.append(f"{where} uses {name}, which leads to downloads marked as never used")

# 2. Everything in Resources, byte for byte: single files, then the two sets of data files.
if any(p.is_symlink() for p in RES.rglob("*")): bad.append("a symlink in Resources")
files = {p.relative_to(RES).as_posix(): p for p in RES.rglob("*") if p.is_file() and p.name != ".DS_Store"}
single = {item["path"]: item for item in LOCK["bundled"]}
sets = {item["path"]: item for item in LOCK["dataSets"]}
present, members = {}, {name: [] for name in sets}
for name, path in files.items():
    if name in single: present[name] = (sha(path.read_bytes()), path.stat().st_size)
    elif name in LOCK["ours"]: pass
    elif RES != ROOT / "Resources" and name in ("LICENSE", "THIRD_PARTY.md"):   # build-app.sh adds these two to the app
        if path.read_bytes() != (ROOT / name).read_bytes(): bad.append(f"differs from the source tree: {name}")
    elif re.fullmatch(r"db-games/[^/]+\.json", name): members["db-games/*.json"].append(name)
    elif re.fullmatch(r"[^/]+\.json", name): members["*.json"].append(name)
    else: bad.append(f"not in the lock: file {name}")
compare("file", present, {name: (item["sha256"], item["size"]) for name, item in single.items()})
compare("data set", {name: (sha("".join(f"{sha(files[n].read_bytes())}  {n}\n" for n in sorted(names)).encode()), len(names)) for name, names in members.items()},
        {name: (item["sha256"], item["files"]) for name, item in sets.items()})
# No program from outside is a Mac program, so nothing here is signed again by build-app.sh and an app holds the
# same bytes as the source tree. One that is added later has to be compared before it is signed.
for name, path in files.items():
    if name in single and path.read_bytes()[:4] in MAGIC[2:6]: bad.append(f"a Mac program, which signing would change: {name}")

# 3. The source tree: no program or archive outside the lock, no packages.
for path in tree():
    name = path.relative_to(ROOT).as_posix()
    if path.is_symlink(): bad.append(f"a symlink in the source tree: {name}"); continue
    with path.open("rb") as handle: head = handle.read(8)
    if head.startswith(tuple(MAGIC)) and name.removeprefix("Resources/") not in single: bad.append(f"not in the lock: program or archive {name}")
    if path.name in ("Package.resolved", "go.sum", "go.work", ".gitmodules", "Podfile", "Cartfile", "package.json", "requirements.txt") or path.name.startswith("Package@swift"):
        bad.append(f"packages from outside: {name}")
    if path.name == "Package.swift" and re.search(r"\.package\s*\(|\.binaryTarget|\.plugin\s*\(|\.systemLibrary|\.macro\s*\(|Package\.Dependency", path.read_text()):
        bad.append(f"external package in {name}")
    if path.name == "Package.swift" and re.search(r"""["'/]local(/|["'])""", path.read_text()): bad.append(f"{name} builds from /local, which nobody checks")
    if path.name == "go.mod" and re.search(r"^\s*(require|replace|toolchain|tool)\b", path.read_text(), re.M): bad.append(f"external module in {name}")

# The Go compiler puts its version, and any module it used, into the program.
helper = RES / "tools/steam-pin.exe"
if helper.is_file():
    data, go = helper.read_bytes(), LOCK["toolchain"]["go"]["version"]
    if f"go{go}".encode() not in data: bad.append(f"steam-pin.exe was not built with Go {go}")
    if b"\ndep\t" in data: bad.append("steam-pin.exe holds a Go module from outside")

for line in bad: print("  " + line)
print(f"  {len(found)} download places, {len(files)} files in {RES.name}, {len(swift)} Swift files: {len(bad)} refused")
sys.exit(1 if bad else 0)
