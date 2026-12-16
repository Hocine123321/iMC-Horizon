import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import fetch_minecraft_dir as f


class Libraries(unittest.TestCase):
    def test_no_rules_means_wanted(self):
        self.assertTrue(f.wanted({"name": "a"}, "osx"))

    def test_an_allow_rule_for_another_os_excludes(self):
        lib = {"rules": [{"action": "allow", "os": {"name": "windows"}}]}
        self.assertFalse(f.wanted(lib, "osx"))
        self.assertTrue(f.wanted(lib, "windows"))

    def test_allow_all_then_disallow_one_os(self):
        lib = {"rules": [{"action": "allow"}, {"action": "disallow", "os": {"name": "osx"}}]}
        self.assertFalse(f.wanted(lib, "osx"))
        self.assertTrue(f.wanted(lib, "linux"))

    def test_arm_suffix_counts_as_the_os(self):
        lib = {"rules": [{"action": "allow", "os": {"name": "osx-arm64"}}]}
        self.assertTrue(f.wanted(lib, "osx"))

    def test_object_path_is_the_first_two_hash_digits(self):
        self.assertEqual(f.object_path("abcdef"), "ab/abcdef")

    def test_the_manifest_must_be_one_the_lock_accepts(self):
        lock = {"minecraft": {"manifest_sha1": "a", "accepted_manifest_sha1": ["b"]}}
        f.check_manifest("a", lock)
        f.check_manifest("b", lock)
        with self.assertRaises(SystemExit):
            f.check_manifest("c", lock)


if __name__ == "__main__":
    unittest.main()
