import json, os, subprocess, sys, tempfile, unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parent.parent / "compare_prepared.py"


def make(root, files):
    for name, data in files.items():
        p = Path(root) / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data if isinstance(data, bytes) else data.encode())


def run(a, b, normalise=None):
    cmd = [sys.executable, "-I", str(TOOL), str(a), str(b)]
    if normalise:
        cmd += ["--normalise", str(normalise)]
    return subprocess.run(cmd, capture_output=True, text=True)


class ComparePrepared(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.a, self.b = Path(self.tmp.name, "a"), Path(self.tmp.name, "b")
        self.addCleanup(self.tmp.cleanup)

    def test_identical_folders_pass(self):
        files = {"facts.json": '{"x": 1}', "sub/t.nbt": b"\x00\x01"}
        make(self.a, files); make(self.b, files)
        self.assertEqual(run(self.a, self.b).returncode, 0)

    def test_extra_file_is_reported(self):
        make(self.a, {"facts.json": "{}"}); make(self.b, {"facts.json": "{}", "extra.json": "{}"})
        r = run(self.a, self.b)
        self.assertEqual(r.returncode, 1)
        self.assertIn("extra.json", r.stdout)

    def test_changed_byte_is_reported(self):
        make(self.a, {"t.nbt": b"\x00\x01"}); make(self.b, {"t.nbt": b"\x00\x02"})
        r = run(self.a, self.b)
        self.assertEqual(r.returncode, 1)
        self.assertIn("t.nbt", r.stdout)

    def test_normalised_field_is_ignored(self):
        make(self.a, {"horizon-resources.json": json.dumps({"schema": 7, "built": "t1"})})
        make(self.b, {"horizon-resources.json": json.dumps({"schema": 7, "built": "t2"})})
        norm = Path(self.tmp.name, "norm.txt")
        norm.write_text("# reason: per-run time\nhorizon-resources.json built\n")
        self.assertEqual(run(self.a, self.b, norm).returncode, 0)
        self.assertEqual(run(self.a, self.b).returncode, 1)

    def test_normalising_does_not_hide_key_order(self):
        make(self.a, {"m.json": '{"a": 1, "b": 2, "built": "x"}'})
        make(self.b, {"m.json": '{"b": 2, "a": 1, "built": "y"}'})
        norm = Path(self.tmp.name, "norm.txt")
        norm.write_text("m.json built\n")
        self.assertEqual(run(self.a, self.b, norm).returncode, 1)

    def test_a_normalised_file_that_is_not_json_is_a_difference_not_a_crash(self):
        make(self.a, {"m.json": "not json"}); make(self.b, {"m.json": "not json either"})
        norm = Path(self.tmp.name, "norm.txt")
        norm.write_text("m.json built\n")
        r = run(self.a, self.b, norm)
        self.assertEqual(r.returncode, 1)
        self.assertIn("m.json", r.stdout)
        self.assertNotIn("Traceback", r.stderr)

    def test_ignore_list_cannot_hide_a_missing_file(self):
        make(self.a, {"horizon-resources.json": "{}"}); self.b.mkdir(parents=True)
        norm = Path(self.tmp.name, "norm.txt")
        norm.write_text("horizon-resources.json built\n")
        r = run(self.a, self.b, norm)
        self.assertEqual(r.returncode, 1)
        self.assertIn("horizon-resources.json", r.stdout)


if __name__ == "__main__":
    unittest.main()
