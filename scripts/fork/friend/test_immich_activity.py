import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPT = HERE / "immich-activity"
FIXTURES = HERE / "fixtures"
FILE_NAMES = ["IMG_0001.HEIC", "IMG_0002.HEIC", "IMG_0003_SECRET.HEIC"]


def run_activity(state_dir, snapshot):
    env = {
        **os.environ,
        "IMMICH_ACTIVITY_DRY_RUN": "1",
        "IMMICH_ACTIVITY_STATE": state_dir,
        "IMMICH_ACTIVITY_SNAPSHOT_FILE": str(snapshot),
    }
    result = subprocess.run([sys.executable, "-B", str(SCRIPT)], env=env, capture_output=True, text=True, check=True)
    return result.stdout


def messages(output):
    found = []
    for block in output.split("--- ntfy ")[1:]:
        header, subject, *body = block.rstrip("\n").split("\n")
        found.append({"priority": header.removeprefix("priority="), "title": subject, "body": "\n".join(body)})
    return found


class ImmichActivityTest(unittest.TestCase):
    def setUp(self):
        self.state = tempfile.TemporaryDirectory()
        self.addCleanup(self.state.cleanup)

    def snapshot_without_failures(self, name):
        snapshot = json.loads((FIXTURES / name).read_text())
        snapshot.pop("uploadFailures")
        path = Path(self.state.name) / f"no-failures-{name}"
        path.write_text(json.dumps(snapshot))
        return path

    def test_first_run_only_records_a_baseline(self):
        self.assertEqual(run_activity(self.state.name, FIXTURES / "activity-after.json"), "")

    def test_each_new_failure_report_sends_one_high_priority_message(self):
        run_activity(self.state.name, FIXTURES / "activity-before.json")
        sent = messages(run_activity(self.state.name, FIXTURES / "activity-after.json"))

        failures = [message for message in sent if message["priority"] == "high"]
        uploads = [message for message in sent if message["priority"] != "high"]
        self.assertEqual(len(failures), 3)
        self.assertEqual([message["priority"] for message in uploads], ["default"])
        self.assertEqual(
            [message["body"].split("\n")[0] for message in failures],
            [
                "Immich: jake's phone could not upload 1 locked-folder item (too large: 1)",
                "Immich: loui's phone could not upload 2 locked-folder items and 1 safety-net item"
                " (asset not found: 2, network: 1)",
                "Immich: loui's phone could not upload 3 safety-net items (server: 3)",
            ],
        )
        self.assertEqual(
            [message["title"] for message in failures],
            ["Immich private upload failed: jake", "Immich private upload failed: loui", "Immich private upload failed: loui"],
        )

    def test_failure_messages_never_name_a_file(self):
        run_activity(self.state.name, FIXTURES / "activity-before.json")
        sent = messages(run_activity(self.state.name, FIXTURES / "activity-after.json"))

        for message in sent:
            if message["priority"] == "high":
                for name in FILE_NAMES:
                    self.assertNotIn(name, message["title"] + message["body"])
        self.assertNotIn("IMG_0003_SECRET.HEIC", "".join(message["body"] for message in sent))

    def test_a_report_is_sent_only_once(self):
        run_activity(self.state.name, FIXTURES / "activity-before.json")
        run_activity(self.state.name, FIXTURES / "activity-after.json")

        self.assertEqual(run_activity(self.state.name, FIXTURES / "activity-after.json"), "")

    def test_a_snapshot_from_before_failure_reports_still_loads(self):
        run_activity(self.state.name, self.snapshot_without_failures("activity-before.json"))
        sent = messages(run_activity(self.state.name, FIXTURES / "activity-after.json"))

        self.assertEqual(len([message for message in sent if message["priority"] == "high"]), 4)


if __name__ == "__main__":
    unittest.main()
