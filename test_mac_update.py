"""Exercise the macOS update check without touching the installed application."""
import pathlib
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest


@unittest.skipUnless(sys.platform == "darwin", "requires macOS codesign")
class UpdateGuard(unittest.TestCase):
    def test_resource_update_changes_ad_hoc_identity(self):
        with tempfile.TemporaryDirectory() as root:
            installed = pathlib.Path(root) / "Original.app"
            candidate = pathlib.Path(root) / "Candidate.app"

            def allowed():
                return subprocess.run(
                    ["bash", "mac/check-update.sh", candidate, installed],
                    capture_output=True,
                ).returncode == 0

            contents = candidate / "Contents"
            (contents / "MacOS").mkdir(parents=True)
            (contents / "Resources").mkdir()
            (contents / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleExecutable": "Fixture",
                "CFBundleIdentifier": "local.palmdesk.host",
                "CFBundlePackageType": "APPL",
            }))
            subprocess.run(["swiftc", "-", "-o", contents / "MacOS/Fixture"],
                           input=b'print("fixture")', check=True)
            sign = ["codesign", "--force", "--sign", "-", candidate]
            subprocess.run(sign, check=True, capture_output=True)
            self.assertTrue(allowed())
            shutil.copytree(candidate, installed)
            self.assertTrue(allowed())
            (contents / "Resources/stream").write_bytes(b"update")
            self.assertFalse(allowed())
            subprocess.run(sign, check=True, capture_output=True)
            self.assertFalse(allowed())
