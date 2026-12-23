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

            def status():
                return subprocess.run(
                    ["bash", "mac/check-update.sh", candidate, installed],
                    capture_output=True,
                ).returncode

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
            self.assertEqual(status(), 0)
            shutil.copytree(candidate, installed)
            self.assertEqual(status(), 0)
            (contents / "Resources/stream").write_bytes(b"update")
            self.assertNotIn(status(), (0, 3))
            subprocess.run(sign, check=True, capture_output=True)
            self.assertEqual(status(), 3)

    def test_other_bundle_identity_is_rejected_even_on_first_install(self):
        with tempfile.TemporaryDirectory() as root:
            root = pathlib.Path(root)
            installed = root / "Standard.app"
            candidate = root / "Interactive.app"
            for app, suffix in [(installed,"host"),(candidate,"interactive")]:
                contents = app / "Contents"
                (contents / "MacOS").mkdir(parents=True)
                (contents / "Info.plist").write_bytes(plistlib.dumps({
                    "CFBundleExecutable":"Fixture",
                    "CFBundleIdentifier":"local.palmdesk."+suffix,
                    "CFBundlePackageType":"APPL",
                }))
                subprocess.run(["swiftc","-","-o",contents/"MacOS/Fixture"],
                               input=b'print("fixture")',check=True)
                subprocess.run(["codesign","--force","--sign","-",app],check=True,capture_output=True)
            for target in [installed, candidate, root/"Missing.app"]:
                check = subprocess.run(["bash","mac/check-update.sh",candidate,target],capture_output=True)
                self.assertNotEqual(check.returncode, 0)
