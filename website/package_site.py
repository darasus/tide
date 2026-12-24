"""Package only reviewed source files for an Amplify Gen 3 source deployment."""
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

root = Path(__file__).resolve().parent
output = root.parent / "dist" / "tide-website.zip"
output.parent.mkdir(exist_ok=True)
with ZipFile(output, "w", ZIP_DEFLATED) as archive:
    for name in ("amplify.jsonc", "package.json", "package-lock.json", "server.js", "store.js"):
        archive.write(root / name, name)
    for pattern in ("migrations/*.sql", "public/*.png", "public/*.svg", "public/*.webp",
                    "public/*.html", "public/*.css", "public/*.js"):
        for path in sorted(root.glob(pattern)):
            archive.write(path, path.relative_to(root))
print(output)
