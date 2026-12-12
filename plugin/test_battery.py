import json
import os
import tempfile
import time
import unittest
from unittest import mock

import battery


class PctTest(unittest.TestCase):
    def test_valid_values(self):
        self.assertEqual(battery.pct(0), 0)
        self.assertEqual(battery.pct(100), 100)

    def test_invalid_values(self):
        for value in (-1, 101, True, "50", None, 1.5):
            self.assertIsNone(battery.pct(value))


class WearStateTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.runtime = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def write_state(self, **values):
        path = os.path.join(self.runtime, battery.WEAR_NAME)
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(values, handle)
        return path

    def test_online_state_is_parsed(self):
        self.write_state(
            online=True,
            left=80,
            right=70,
            case=50,
            left_charging=True,
            left_in_case=False,
            right_in_case=True,
            left_in_ear=True,
            right_in_ear=False,
            mac="AA:BB:CC:DD:EE:FF",
            settings={"anc": "active"},
        )
        levels, charging, _, in_case, ear, settings, _, online, busy = battery.from_wear(self.runtime)
        self.assertEqual(levels, {"left": 80, "right": 70, "case": 50})
        self.assertTrue(charging["left"])
        self.assertTrue(in_case["right"])
        self.assertEqual(ear["left"], True)
        self.assertEqual(settings, {"anc": "active"})
        self.assertTrue(online)
        self.assertFalse(busy)

    def test_busy_offline_state_is_kept(self):
        self.write_state(online=False, channel_busy=True)
        result = battery.from_wear(self.runtime)
        self.assertIsNotNone(result)
        self.assertFalse(result[7])
        self.assertTrue(result[8])

    def test_plain_offline_state_is_ignored(self):
        self.write_state(online=False, channel_busy=False)
        self.assertIsNone(battery.from_wear(self.runtime))

    def test_stale_state_is_ignored(self):
        path = self.write_state(online=True, left=80)
        old = time.time() - battery.WEAR_MAX_AGE - 5
        os.utime(path, (old, old))
        self.assertIsNone(battery.from_wear(self.runtime))

    def test_daemon_running_checks_socket(self):
        self.assertFalse(battery.daemon_running(self.runtime))
        open(os.path.join(self.runtime, "pixelbuds-wear.sock"), "w").close()
        self.assertTrue(battery.daemon_running(self.runtime))


class BudMacTest(unittest.TestCase):
    def test_environment_wins(self):
        with mock.patch.dict(os.environ, {"PIXELBUDS_MAC": "AA:BB:CC:DD:EE:FF"}):
            self.assertEqual(battery.bud_mac(), "AA:BB:CC:DD:EE:FF")


if __name__ == "__main__":
    unittest.main()
