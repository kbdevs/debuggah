import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / "skills/debuggah/scripts/review.py"
SPEC = importlib.util.spec_from_file_location("review", SCRIPT)
review = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(review)


DEVICE = "test-device"
BUNDLE = "example.app"
UUID = "12345678-1234-5678-1234-567812345678"
STAMP = "1700000000000"
ROOT = "Library/Caches/Debuggah"


class ReviewTests(unittest.TestCase):
    def test_discover_only_closed_new_clip_paths(self):
        paths = [
            f"/container/{ROOT}/{UUID}/{STAMP}.ready",
            f"/container/{ROOT}/{UUID}/{STAMP}.ready/mic.caf",
            f"/container/{ROOT}/{UUID}/{STAMP}.ready/00001.jpg",
            f"/container/{ROOT}/{UUID}/{STAMP}.ready/../../secret.txt",
            f"/container/{ROOT}/{UUID}/{STAMP}.ready/private.txt",
            f"/container/{ROOT}/{UUID}/{STAMP}",
        ]
        clips = review.discover_clips(paths, 1699999999)
        self.assertEqual(list(clips), [(UUID, STAMP, "ready")])
        self.assertEqual(clips[(UUID, STAMP, "ready")], f"{ROOT}/{UUID}/{STAMP}.ready")
        self.assertEqual(review.discover_clips(paths, 1700000000), {})

    def test_main_copies_allowlisted_files_and_publishes_atomically(self):
        folder = f"{UUID}/{STAMP}.end"
        copied_sources = []

        def fake_run(args):
            if args[0:3] == ["device", "info", "files"]:
                self.assertIn("--recurse", args)
                json_path = Path(args[args.index("--json-output") + 1])
                names = [folder, f"{folder}/mic.caf", f"{UUID}/{STAMP}.part", f"../{folder}"]
                json_path.write_text(json.dumps({"result": {"files": [{"name": n} for n in names]}}))
                return
            source = args[args.index("--source") + 1]
            destination = Path(args[args.index("--destination") + 1])
            copied_sources.append(source)
            destination.mkdir()
            for name in ["mic.caf", "00000.jpg", "extra.dat", "outside.jpg"]:
                (destination / name).write_bytes(source.encode())
            (destination / "00009.jpg").symlink_to("extra.dat")

        with tempfile.TemporaryDirectory() as temp, patch.object(review, "run_devicectl", side_effect=fake_run):
            output = Path(temp) / "clips"
            code = review.main(["--device", DEVICE, "--bundle-id", BUNDLE, "--output", str(output)])
            self.assertEqual(code, 0)
            published = output / f"{UUID}_{STAMP}_end"
            self.assertTrue((published / "mic.caf").is_file())
            self.assertTrue((published / "00000.jpg").is_file())
            self.assertTrue((published / "note.json").is_file())
            self.assertEqual(json.loads((published / "note.json").read_text())["timestamp_ms"], int(STAMP))
            self.assertFalse((published / "00009.jpg").is_symlink())
            self.assertFalse((published / "extra.dat").exists())
            self.assertEqual(review.main(["--device", DEVICE, "--bundle-id", BUNDLE, "--output", str(output)]), 0)
            self.assertEqual(copied_sources, [f"{ROOT}/{folder}"])
            self.assertFalse(list(output.glob(".review-*")))

    def test_watcher_respects_review_markers_and_deadline(self):
        with tempfile.TemporaryDirectory() as temp, patch.object(review, "device_files", return_value=[]) as read:
            args = ["--device", DEVICE, "--bundle-id", BUNDLE, "--output", temp, "--check"]
            self.assertEqual(review.main([*args, "--until", "1"]), 0)
            read.assert_not_called()
            self.assertEqual(review.main(args), 2)
            folder = Path(temp) / "take"
            folder.mkdir()
            (folder / "note.json").write_text("{}")
            self.assertEqual(review.main(args), 0)
            (folder / ".reviewed").touch()
            self.assertEqual(review.main(args), 2)

    def test_copy_failure_does_not_publish_partial_clip(self):
        clip = f"{ROOT}/{UUID}/{STAMP}.ready"
        with tempfile.TemporaryDirectory() as temp, patch.object(review, "copy_folder", side_effect=review.ReviewError("copy failed")):
            output = Path(temp)
            with self.assertRaises(review.ReviewError):
                review.publish_clip(DEVICE, BUNDLE, (UUID, STAMP, "ready"), clip, output, False)
            self.assertEqual(list(output.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
