"""Stamp the same release version into both apps in a disposable build checkout."""
from pathlib import Path
import re
import subprocess
import sys


MANIFEST = Path("Cargo.toml")
# Match only Tide's package in the lockfile. Dependencies can share its version.
FIELDS = {
    MANIFEST: r'^\[package\]\r?\nname = "tide"\r?\nversion = "([^"\r\n]+)"\r?$',
    Path("Cargo.lock"): r'^\[\[package\]\]\r?\nname = "tide"\r?\nversion = "([^"\r\n]+)"\r?$',
    Path("apps/windows/Tide.csproj"): r'^[ \t]*<Version>([^<\r\n]+)</Version>\r?$',
}


def parse_version(value):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", value):
        raise ValueError(f"Expected a three-part release version, got {value!r}")
    major, minor, patch = map(int, value.split("."))
    if value != f"{major}.{minor}.{patch}" or major > 255 or minor > 255 or patch > 65535:
        raise ValueError(f"Invalid Tide version {value!r} (no leading zeros, MSI maximum 255.255.65535)")
    return major, minor, patch


def version_field(path):
    # Preserve the checkout's exact bytes, including CRLF on Windows.
    text = path.read_bytes().decode("utf-8")
    matches = list(re.finditer(FIELDS[path], text, re.MULTILINE))
    if len(matches) != 1:
        raise ValueError(f"Expected exactly one Tide version in {path}")
    return matches[0]


def source_version():
    version = version_field(MANIFEST).group(1)
    parse_version(version)
    return version


def release_version():
    """Each commit on main gets a stable patch, even on a retry or after a failed build."""
    def git(*args):
        return subprocess.check_output(["git", *args], text=True).strip()

    if git("rev-parse", "--is-shallow-repository") != "false":
        raise ValueError("Release numbering requires full main history")
    major, minor, patch = parse_version(source_version())
    # Follow the package version line, ignoring edits to dependency versions below it.
    base = git("blame", "--first-parent", "--porcelain", "-L", '/^version = "/,+1',
               "HEAD", "--", "Cargo.toml").split()[0]
    offset = int(git("rev-list", "--first-parent", "--count", f"{base}..HEAD"))
    version = f"{major}.{minor}.{patch + offset}"
    parse_version(version)
    return version


def stamp(version):
    baseline = source_version()
    if parse_version(version) < parse_version(baseline):
        raise ValueError(f"Release version must be at least {baseline}")
    # Check every replacement before changing any files.
    changes = {}
    for path in FIELDS:
        match = version_field(path)
        if match.group(1) != baseline:
            raise ValueError(f"Tide version in {path} does not match {MANIFEST}")
        start, end = match.span(1)
        changes[path] = match.string[:start] + version + match.string[end:]
    for path, text in changes.items():
        path.write_bytes(text.encode("utf-8"))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python3 scripts/stamp_version.py VERSION")
    try:
        stamp(sys.argv[1])
    except ValueError as error:
        sys.exit(str(error))
