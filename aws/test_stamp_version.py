import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from scripts.stamp_version import parse_version, release_version, source_version, stamp


class StampVersionTest(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(temp.name)
        self.manifest = Path("Cargo.toml")
        self.lock = Path("Cargo.lock")
        self.project = Path("apps/windows/Tide.csproj")
        self.project.parent.mkdir(parents=True)
        self.manifest.write_bytes(b'[package]\nname = "tide"\nversion = "0.3.9"\n')
        self.dependency = b'[[package]]\nname = "other"\nversion = "0.3.9"\n'
        self.lock.write_bytes(self.dependency + b'[[package]]\nname = "tide"\nversion = "0.3.9"\n')
        self.project.write_bytes(b'<PropertyGroup>\r\n    <Version>0.3.9</Version>\r\n</PropertyGroup>\r\n')

    def test_only_tide_changes(self):
        self.assertEqual(source_version(), "0.3.9")
        stamp("0.3.10")
        self.assertEqual(source_version(), "0.3.10")
        self.assertEqual(self.lock.read_bytes(), self.dependency + b'[[package]]\nname = "tide"\nversion = "0.3.10"\n')
        self.assertEqual(self.project.read_bytes(), b'<PropertyGroup>\r\n    <Version>0.3.10</Version>\r\n</PropertyGroup>\r\n')

    def test_rejects_bad_baselines_before_writing(self):
        for invalid in (b"", b"  <Version>0.3.8</Version>", self.project.read_bytes() * 2):
            self.project.write_bytes(invalid)
            with self.assertRaises(ValueError):
                stamp("0.3.10")
            self.assertEqual(source_version(), "0.3.9")
            self.assertIn(b'name = "tide"\nversion = "0.3.9"', self.lock.read_bytes())

    def test_release_version_follows_main_history(self):
        def git(*args):
            subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.com",
                            "-c", "commit.gpgSign=false", *args], check=True, stdout=subprocess.PIPE)

        git("init", "-q", "-b", "main")
        git("add", "Cargo.toml")
        git("commit", "-m", "Set baseline")
        self.assertEqual(release_version(), "0.3.9")

        git("switch", "-q", "-c", "feature")
        git("commit", "--allow-empty", "-m", "Work in progress")
        git("commit", "--allow-empty", "-m", "Finish feature")
        git("switch", "-q", "main")
        git("merge", "--no-ff", "-m", "Merge feature", "feature")
        self.assertEqual(release_version(), "0.3.10")

        self.manifest.write_bytes(self.manifest.read_bytes() + b'[dependencies.test]\nversion = "1"\n')
        git("commit", "-am", "Change an unrelated manifest field")
        self.assertEqual(release_version(), "0.3.11")

        git("switch", "-q", "-c", "next-minor")
        stamp("0.4.0")
        git("commit", "-am", "Set next baseline")
        git("switch", "-q", "main")
        git("merge", "--no-ff", "-m", "Merge version bump", "next-minor")
        self.assertEqual(release_version(), "0.4.0")
        git("commit", "--allow-empty", "-m", "Next release")
        self.assertEqual(release_version(), "0.4.1")

        stamp("0.4.65535")
        git("commit", "-am", "Last valid MSI patch")
        self.assertEqual(release_version(), "0.4.65535")
        git("commit", "--allow-empty", "-m", "Would overflow the MSI version")
        with self.assertRaises(ValueError):
            release_version()

    def test_release_numbers(self):
        self.assertEqual(parse_version("255.255.65535"), (255, 255, 65535))
        for bad in ("v1.2.3", "1.2", "1.2.3.4", "1.02.3", "1.2.3\n", "256.0.0", "0.256.0", "0.0.65536"):
            with self.subTest(version=bad), self.assertRaises(ValueError):
                parse_version(bad)
        with self.assertRaises(ValueError):
            stamp("0.3.8")
