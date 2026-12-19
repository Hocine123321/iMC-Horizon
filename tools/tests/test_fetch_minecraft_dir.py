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


class Republish(unittest.TestCase):
    GAME = {"client_sha1": "c1", "server_sha1": "s1", "java_major": 25, "accepted_manifest_sha1": ["old"]}

    def meta(self, client="c1", server="s1", java=25):
        return {"downloads": {"client": {"sha1": client}, "server": {"sha1": server}},
                "javaVersion": {"majorVersion": java}, "assetIndex": {"sha1": "ai"}}

    def test_unchanged_jars_are_reported_with_a_snippet_to_paste(self):
        unchanged, text = f.describe_republish("new", self.meta(), self.GAME)
        self.assertTrue(unchanged)
        self.assertIn('"accepted_manifest_sha1": [\n    "old",\n    "new"', text)
        self.assertIn("ai", text)

    def test_a_changed_jar_is_named_and_gets_no_snippet(self):
        unchanged, text = f.describe_republish("new", self.meta(server="s2"), self.GAME)
        self.assertFalse(unchanged)
        self.assertIn("server_sha1", text)
        self.assertNotIn("accepted_manifest_sha1", text)


class Retries(unittest.TestCase):
    def test_a_timeout_is_tried_again_and_the_third_answer_counts(self):
        calls = []

        def flaky():
            calls.append(1)
            if len(calls) < 3:
                raise OSError("timed out")
            return "ok"

        self.assertEqual(f.retrying(flaky, attempts=4, pause=0), "ok")
        self.assertEqual(len(calls), 3)

    def test_the_last_failure_is_raised(self):
        def never():
            raise OSError("down")

        with self.assertRaises(OSError):
            f.retrying(never, attempts=2, pause=0)


if __name__ == "__main__":
    unittest.main()
