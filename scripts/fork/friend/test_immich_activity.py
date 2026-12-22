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


def run_activity(state_dir, snapshot, now="2026-12-20T10:05:00Z"):
    env = {
        **os.environ,
        "IMMICH_ACTIVITY_DRY_RUN": "1",
        "IMMICH_ACTIVITY_STATE": state_dir,
        "IMMICH_ACTIVITY_SNAPSHOT_FILE": str(snapshot),
        "IMMICH_ACTIVITY_NOW": now,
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


class CheckInAlertTest(unittest.TestCase):
    def setUp(self):
        self.state = tempfile.TemporaryDirectory()
        self.addCleanup(self.state.cleanup)
        self.snapshot = json.loads((FIXTURES / "check-ins.json").read_text())
        self.runs = 0

    def loui(self, **changes):
        self.snapshot["backupCheckIns"]["u-loui"].update(changes)

    def run_at(self, now):
        self.runs += 1
        path = Path(self.state.name) / f"snapshot-{self.runs}.json"
        path.write_text(json.dumps(self.snapshot))
        return messages(run_activity(self.state.name, path, now=now))

    def test_first_run_only_records_a_baseline(self):
        self.loui(backgroundRefreshAvailable=False)

        self.assertEqual(self.run_at("2026-12-23T10:00:00Z"), [])

    def test_a_stalled_phone_alerts_once_per_stall_and_re_arms_after_a_check_in(self):
        self.run_at("2026-12-20T10:05:00Z")
        self.assertEqual(self.run_at("2026-12-22T09:59:00Z"), [])

        stalled = self.run_at("2026-12-22T10:00:00Z")
        self.assertEqual([(m["priority"], m["title"]) for m in stalled],
                         [("high", "Immich backup stalled: jake"), ("high", "Immich backup stalled: loui")])
        self.assertEqual(
            stalled[1]["body"],
            "Immich: loui's phone has not checked in for 48 hours."
            " If Immich no longer opens, refresh it in AltStore; otherwise open it once.\n"
            "last check-in 2026-12-20T10:00:00.000Z, last upload 2026-12-20T09:55:00.000Z,"
            " 12 timeline items waiting, app 4.0.0",
        )
        self.assertEqual(self.run_at("2026-12-23T10:00:00Z"), [])

        self.loui(receivedAt="2026-12-23T11:00:00.000Z")
        self.assertEqual(self.run_at("2026-12-23T11:05:00Z"), [])
        again = self.run_at("2026-12-25T11:00:00Z")
        self.assertEqual([m["title"] for m in again], ["Immich backup stalled: loui"])

    def test_a_user_who_never_checked_in_is_never_called_stalled(self):
        self.run_at("2026-12-20T10:05:00Z")
        sent = self.run_at("2026-12-30T10:00:00Z")

        self.assertNotIn("new", " ".join(m["title"] for m in sent))

    def test_background_refresh_off_alerts_once_per_change(self):
        self.run_at("2026-12-20T10:05:00Z")
        self.loui(backgroundRefreshAvailable=False)

        sent = self.run_at("2026-12-20T10:10:00Z")
        self.assertEqual([(m["priority"], m["title"]) for m in sent], [("high", "Immich backup at risk: loui")])
        self.assertEqual(
            sent[0]["body"].split("\n")[0],
            "Immich: loui's phone has Background App Refresh off for Immich, so backups only run while the app is open.",
        )
        self.assertEqual(self.run_at("2026-12-20T10:15:00Z"), [])

        self.loui(backgroundRefreshAvailable=True)
        self.assertEqual(self.run_at("2026-12-20T10:20:00Z"), [])
        self.loui(backgroundRefreshAvailable=False)
        self.assertEqual([m["title"] for m in self.run_at("2026-12-20T10:25:00Z")], ["Immich backup at risk: loui"])

    def test_low_power_mode_alerts_only_once_it_has_been_on_for_a_day(self):
        self.run_at("2026-12-20T10:05:00Z")
        self.loui(lowPowerMode=True, lowPowerModeSince="2026-12-20T10:00:00.000Z", receivedAt="2026-12-21T09:00:00.000Z")

        self.assertEqual(self.run_at("2026-12-21T09:59:00Z"), [])
        sent = self.run_at("2026-12-21T10:00:00Z")
        self.assertEqual([m["title"] for m in sent], ["Immich backup at risk: loui"])
        self.assertEqual(
            sent[0]["body"].split("\n")[0],
            "Immich: loui's phone has been in Low Power Mode since 2026-12-20T10:00:00.000Z, which pauses background backups.",
        )
        self.assertEqual(self.run_at("2026-12-21T10:05:00Z"), [])

    def test_photo_access_that_is_not_full_alerts_once_per_level(self):
        self.run_at("2026-12-20T10:05:00Z")
        self.loui(photoAccess="limited")

        limited = self.run_at("2026-12-20T10:10:00Z")
        self.assertEqual(
            [m["body"].split("\n")[0] for m in limited],
            ["Immich: loui's phone only lets Immich see some photos, so new photos may not be backed up."],
        )
        self.assertEqual(self.run_at("2026-12-20T10:15:00Z"), [])

        self.loui(photoAccess="denied")
        denied = self.run_at("2026-12-20T10:20:00Z")
        self.assertEqual(
            [m["body"].split("\n")[0] for m in denied],
            ["Immich: loui's phone does not let Immich read photos, so nothing is backed up."],
        )

    def check_in_daily(self, first_day, last_day, **changes):
        sent = []
        for day in range(first_day, last_day + 1):
            at = f"2026-12-{day:02}T10:00:00.000Z"
            self.loui(**{"receivedAt": at, **{key: value(at) if callable(value) else value for key, value in changes.items()}})
            sent += [(day, m) for m in self.run_at(at) if "loui" in m["title"]]
        return sent

    def test_a_phone_that_checks_in_but_uploads_nothing_alerts_after_two_days(self):
        sent = self.check_in_daily(20, 24, waitingCount=3, lastUploadAt="2026-12-20T09:55:00.000Z")

        self.assertEqual([(day, m["priority"], m["title"]) for day, m in sent],
                         [(22, "high", "Immich backup at risk: loui")])
        self.assertEqual(
            sent[0][1]["body"].split("\n")[0],
            "Immich: loui's phone checks in but has uploaded nothing for 48 hours, with 3 timeline items waiting."
            " Videos wait for Wi-Fi, so this can be normal while away from it.",
        )

    def test_a_phone_with_nothing_waiting_is_not_stuck_however_old_its_last_upload(self):
        self.assertEqual(self.check_in_daily(20, 30, waitingCount=0, lastUploadAt="2026-12-01T09:55:00.000Z"), [])

    def test_a_new_photo_after_a_quiet_spell_is_not_called_stuck(self):
        self.check_in_daily(20, 23, waitingCount=0, lastUploadAt="2026-12-20T09:55:00.000Z")

        self.assertEqual(self.check_in_daily(24, 25, waitingCount=1), [])

    def test_a_phone_back_after_days_switched_off_gets_time_to_catch_up(self):
        self.check_in_daily(20, 20, waitingCount=1, lastUploadAt="2026-12-20T09:55:00.000Z")

        self.assertEqual(self.check_in_daily(25, 26, waitingCount=40), [])

    def test_a_few_items_that_never_upload_alert_after_a_week_even_when_others_do(self):
        sent = self.check_in_daily(20, 29, waitingCount=2, lastUploadAt=lambda at: at)

        self.assertEqual([(day, m["title"]) for day, m in sent], [(27, "Immich backup at risk: loui")])
        self.assertEqual(
            sent[0][1]["body"].split("\n")[0],
            "Immich: loui's phone has not caught up for 7 days: 2 timeline items waiting, and some may be failing.",
        )

    def test_files_the_server_will_not_take_alert_once_and_again_when_more_appear(self):
        self.check_in_daily(20, 20, waitingCount=0)
        sent = self.check_in_daily(21, 29, refusedCount=1)
        self.assertEqual(
            [m["body"].split("\n")[0] for _, m in sent],
            [
                "Immich: loui's phone holds 1 timeline item of a file type the server does not accept, so not backed up."],
        )

        self.assertEqual([m["title"] for _, m in self.check_in_daily(30, 30, refusedCount=2)],
                         ["Immich backup at risk: loui"])

    def test_live_photos_left_without_their_video_alert_once_after_two_days_without_progress(self):
        self.check_in_daily(10, 10, waitingCount=0)
        sent = self.check_in_daily(11, 12, waitingCount=0, missingVideoCount=8)
        sent += self.check_in_daily(13, 25, waitingCount=0, missingVideoCount=2)

        self.assertEqual([(day, m["priority"], m["title"]) for day, m in sent],
                         [(15, "high", "Immich backup at risk: loui")])
        self.assertEqual(
            sent[0][1]["body"].split("\n")[0],
            "Immich: loui's phone has 2 Live Photos whose video is not on the server, with no progress for 48 hours."
            " The photos themselves are backed up. The server may be refusing the videos,"
            " or the phone may no longer have them.",
        )

    def test_more_live_photos_without_their_video_alert_again(self):
        self.check_in_daily(10, 13, waitingCount=0, missingVideoCount=1)

        self.assertEqual([day for day, _ in self.check_in_daily(14, 20, waitingCount=0, missingVideoCount=2)], [14])

    def test_live_photos_that_get_their_video_are_never_mentioned(self):
        sent = self.check_in_daily(10, 11, waitingCount=0, missingVideoCount=8)
        sent += self.check_in_daily(12, 20, waitingCount=0, missingVideoCount=0)

        self.assertEqual(sent, [])

    def test_private_items_that_never_start_uploading_alert_after_two_days(self):
        sent = self.check_in_daily(20, 24, waitingCount=0, privateWaitingCount=5)

        self.assertEqual([(day, m["priority"], m["title"]) for day, m in sent],
                         [(22, "high", "Immich backup at risk: loui")])
        self.assertEqual(
            sent[0][1]["body"].split("\n")[0],
            "Immich: loui's phone has secured no private items (Hidden or Safety Net) for 48 hours, with 5 waiting."
            " Hidden photos already on the server may still show in the timeline."
            " Videos wait for Wi-Fi, so this can be normal while away from it.",
        )

    def test_private_items_that_keep_uploading_are_not_called_stuck(self):
        left = iter([50, 40, 30, 20, 10, 0])

        self.assertEqual(self.check_in_daily(20, 25, waitingCount=0, privateWaitingCount=lambda at: next(left)), [])

    def test_a_private_item_that_never_uploads_alerts_after_a_week_even_when_others_do(self):
        waiting = iter([1, 3, 1, 3, 1, 3, 1, 3])
        sent = self.check_in_daily(20, 27, waitingCount=0, privateWaitingCount=lambda at: next(waiting))

        self.assertEqual([day for day, _ in sent], [27])
        self.assertEqual(
            sent[0][1]["body"].split("\n")[0],
            "Immich: loui's phone has not caught up on private items (Hidden or Safety Net) for 7 days: 3 waiting.",
        )

    def test_originals_the_server_lost_or_damaged_alert_when_more_appear_and_every_week(self):
        self.snapshot["damagedOriginals"] = {}
        self.run_at("2026-12-20T10:05:00Z")
        self.snapshot["damagedOriginals"] = {"missing_file": 1, "checksum_mismatch": 2}

        sent = self.run_at("2026-12-20T10:10:00Z")
        self.assertEqual([(m["priority"], m["title"]) for m in sent], [("high", "Immich server: photos at risk")])
        self.assertEqual(
            sent[0]["body"],
            "Immich recorded these photos as backed up, but its own check found 1 original file missing and"
            " 2 original files changed or damaged. Restore the files from backup. Administration, then Maintenance, lists them;"
            " deleting a report there bins the photo too.",
        )
        self.loui(receivedAt="2026-12-27T10:00:00.000Z")
        self.snapshot["backupCheckIns"].pop("u-jake")
        self.assertEqual(self.run_at("2026-12-20T10:15:00Z"), [])

        self.snapshot["damagedOriginals"]["missing_file"] = 2
        self.assertEqual(len(self.run_at("2026-12-20T10:20:00Z")), 1)
        self.assertEqual(self.run_at("2026-12-27T10:15:00Z"), [])
        self.assertEqual(len(self.run_at("2026-12-27T10:20:00Z")), 1)

        self.snapshot["damagedOriginals"] = {}
        self.assertEqual(self.run_at("2026-12-28T10:20:00Z"), [])

    def test_a_problem_that_lasts_is_repeated_every_week(self):
        self.run_at("2026-12-20T10:05:00Z")
        titles = [(day, m["title"]) for day in range(21, 32) for m in self.run_at(f"2026-12-{day}T10:05:00Z") if "loui" in m["title"]]

        self.assertEqual(titles, [(22, "Immich backup stalled: loui"), (29, "Immich backup stalled: loui")])

    def test_problems_alerted_before_repeats_existed_are_not_sent_again_at_once(self):
        self.loui(backgroundRefreshAvailable=False)
        legacy = {**self.snapshot, "checkInAlerts": {
            "u-loui": {"stalledAt": "2026-12-20T10:00:00.000Z", "conditions": ["background-refresh-off"]}}}
        (Path(self.state.name) / "snapshot.json").write_text(json.dumps(legacy))

        sent = self.run_at("2026-12-23T10:00:00Z")

        self.assertEqual([m["title"] for m in sent if "loui" in m["title"]], [])

    def test_a_state_from_before_check_ins_still_loads_and_alerts(self):
        legacy = dict(self.snapshot)
        legacy.pop("backupCheckIns")
        (Path(self.state.name) / "snapshot.json").write_text(json.dumps(legacy))
        self.loui(photoAccess="denied")

        sent = self.run_at("2026-12-20T10:05:00Z")

        self.assertEqual([m["title"] for m in sent], ["Immich backup at risk: loui"])


if __name__ == "__main__":
    unittest.main()
