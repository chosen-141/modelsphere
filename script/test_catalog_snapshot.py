"""Exercise the snapshot CLI against two local, file-backed repositories."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest

import yaml


class SnapshotTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.archive = self.root / "snapshot.tar.gz"
        (self.root / "index.json").write_text('{"models": []}')

    def snapshot(self, versions, constraint, *pins):
        variant = json.dumps({"chart": {"name": "engine", "version": constraint}}).encode()
        (self.root / "one.yaml").write_bytes(variant)
        record = {"id": "one", "path": "one.yaml",
                  "digest": "sha256:" + hashlib.sha256(variant).hexdigest()}
        (self.root / "index-v2.json").write_text(json.dumps({
            "models": [{"name": "demo", "variants": [record]}]}))
        entries = []
        for version in versions:
            name = f"engine-{version}.tgz"
            data = version.encode()
            (self.root / name).write_bytes(data)
            entries.append({"version": version, "urls": [name],
                            "digest": hashlib.sha256(data).hexdigest()})
        (self.root / "index.yaml").write_text(yaml.safe_dump({"entries": {"engine": entries}}))
        url = self.root.as_uri()
        return subprocess.run(
            [sys.executable, Path(__file__).with_name("catalog_snapshot.py"), self.archive,
             *[f"--pin=engine={p}" for p in pins]],
            env=dict(os.environ, CATALOG_URL=url, CHARTS_URL=url),
            text=True, capture_output=True)

    def check_charts(self, result, expected):
        self.assertEqual(result.returncode, 0, result.stderr)
        with tarfile.open(self.archive) as tar:
            index = yaml.safe_load(tar.extractfile("helm-charts/index.yaml"))
            releases = index["entries"]["engine"]
            self.assertCountEqual([r["version"] for r in releases], expected)
            for release in releases:
                payload = tar.extractfile("helm-charts/" + release["urls"][0]).read()
                self.assertEqual(payload.decode(), release["version"])

    def test_explicit_pin_for_prerelease_only_chart(self):
        rc = "1.1.0-rc.2"
        self.check_charts(self.snapshot([rc], rc, rc), [rc])

    def test_older_pin_does_not_displace_latest_stable(self):
        releases = ["1.0.0", "1.1.0", "1.2.0-rc.1"]
        self.check_charts(self.snapshot(releases, ">=1.0.0", "1.0.0"), releases[:2])

    def test_unpinned_prerelease_is_not_a_default(self):
        result = self.snapshot(["1.1.0-rc.2"], "")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("--pin", result.stderr)
        self.assertFalse(self.archive.exists())

    def test_pin_cannot_override_a_stable_constraint(self):
        rc = "1.1.0-rc.2"
        result = self.snapshot([rc], ">=1.0.0", rc)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no engine chart", result.stderr)
        self.assertFalse(self.archive.exists())

    def test_nonexistent_pin(self):
        result = self.snapshot(["1.1.0-rc.2"], "", "1.1.0-rc.3")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no such release", result.stderr)
        self.assertFalse(self.archive.exists())


if __name__ == "__main__":
    unittest.main()
