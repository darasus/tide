"""Generate offline notices for the native Tide builds from the locked Cargo graph."""
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
EXTRA = ROOT / "scripts/licenses"
# Upstream notices missing from the published crates. See scripts/licenses/README.md.
SUPPLEMENTS = {
    "assert_cfg": "assert_cfg",
    "commoncrypto": "commoncrypto",
    "commoncrypto-sys": "commoncrypto",
    "governor": "governor",
    "seahash": "seahash",
    "taffy": "taffy",
}
WINDOWS = "--windows" in sys.argv
FILE = re.compile(r"^(LICEN[CS]E|COPYING|NOTICE|COPYRIGHT|AUTHORS)(?:$|[-_.])", re.I)


def cargo(*args):
    return subprocess.check_output(["cargo", *args, "--locked"], cwd=ROOT, text=True, encoding="utf-8")


def inventory():
    packages = {}
    targets = ("x86_64-pc-windows-msvc",) if WINDOWS else ("aarch64-apple-darwin", "x86_64-apple-darwin")
    for target in targets:
        meta = json.loads(cargo("metadata", "--format-version", "1", "--filter-platform", target))
        # Metadata alone includes features enabled only for tests or build tools.
        tree = cargo("tree", "--target", target, "-e", "normal", "--prefix", "none",
                     "--no-dedupe", "--format", "{p}")
        used = {" ".join(line.split()[:2]) for line in tree.splitlines()}
        for p in meta["packages"]:
            key = p["name"] + " v" + p["version"]
            if key in used:
                used.remove(key)
                if p["id"] != meta["resolve"]["root"]:
                    packages[key] = p
        if used:
            raise ValueError(f"Unknown packages on {target}: {sorted(used)}")
    return dict(sorted(packages.items()))


def licenses(p, apache):
    name, terms = p["name"], p["license"]
    root = Path(p["manifest_path"]).parent
    paths = sorted(f for f in root.rglob("*") if f.is_file() and FILE.match(f.name)
                   and f.suffix != ".rs" and f.relative_to(root).parts[0] != "tests")
    if name in SUPPLEMENTS:
        paths.append(EXTRA / (SUPPLEMENTS[name] + ".txt"))
    if name.startswith("librqbit") and not paths:
        paths.append(EXTRA / "rqbit.txt")
    if "github.com/madsmtm/objc2" in (p["repository"] or "") and terms == "MIT":
        paths.extend([EXTRA / "objc2.txt", EXTRA / "objc2-project.md"])
    if "Apache-2.0" in terms and (not paths or terms == "Apache-2.0"):
        paths.append(apache)
    if not paths:
        raise ValueError(f"Missing license for {name}")
    return paths


def generate(packages):
    reviewed = "".join(f"{key}  {p['license']}\n" for key, p in packages.items())
    if "--inventory" in sys.argv:
        return reviewed
    if reviewed != (EXTRA / ("inventory-windows.txt" if WINDOWS else "inventory.txt")).read_text(encoding="utf-8"):
        raise ValueError("Dependencies changed. Review licenses and regenerate the inventory.")
    platform = "Windows x64" if WINDOWS else "macOS"
    cpus = "Windows x64" if WINDOWS else "Apple silicon and Intel"
    parts = [f"Tide for {platform} • Licenses and third-party notices", (ROOT / "LICENSE").read_text(encoding="utf-8"),
             "Rust standard library notices accompany this document in COPYRIGHT-library.html.",
             "The unmodified MPL-2.0 source for option-ext 0.2.0 follows the license texts.\n"
             "Original archive: https://static.crates.io/crates/option-ext/option-ext-0.2.0.crate",
             f"Components for {cpus} (including procedural macros)\n"
             "Numbers refer to the full texts below. Where only Apache-2.0 is supplied\n"
             "for a dual-licensed crate, Tide uses that option."]
    apache = Path(packages["anyhow v1.0.105"]["manifest_path"]).parent / "LICENSE-APACHE"
    texts = {}
    for key, p in packages.items():
        refs = []
        for f in licenses(p, apache):
            content = f.read_text(encoding="utf-8").strip()
            if not content:
                raise ValueError(f"Empty notice: {f}")
            refs.append(str(texts.setdefault(content, len(texts) + 1)))
        parts.append(f"{key}  •  {p['license']}  •  [{', '.join(refs)}]\n"
                     f"https://crates.io/crates/{p['name']}/{p['version']}")
    for text, number in texts.items():
        parts.append(f"===== [{number}] =====\n\n{text}")
    root = Path(packages["option-ext v0.2.0"]["manifest_path"]).parent
    parts.append("===== option-ext 0.2.0 source (MPL-2.0) =====")
    for f in [root / "Cargo.toml.orig", root / "README.md", *sorted((root / "src").glob("*.rs"))]:
        parts.append(f"--- {str(f.relative_to(root)).removesuffix('.orig')} ---\n{f.read_text(encoding='utf-8')}")
    return "\n\n".join(parts) + "\n"


if __name__ == "__main__":
    sys.stdout.buffer.write(generate(inventory()).encode("utf-8"))
