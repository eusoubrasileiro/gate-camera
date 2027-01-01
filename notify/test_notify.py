"""python3 notify/test_notify.py"""
import importlib.util
import os
import pathlib
import time
import unittest

spec = importlib.util.spec_from_file_location("n", pathlib.Path(__file__).with_name("gate-notify.py"))
n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(n)


os.environ["TZ"] = "America/Sao_Paulo"
time.tzset()
NOON = 1798815600  # 1/1/2027 12:00; the small numbers in the other tests are at night


def alert(i, start, *objects, zones=("gate_area", "our_side", "gate_vehicle")):
    return {"id": i, "start_time": start, "seen": [(o, list(zones)) for o in objects]}


class Notices(unittest.TestCase):
    def setUp(self):
        self.gate = n.Gate()
        self.gate.pick([], 0)

    def told(self, now, *alerts):
        a = self.gate.pick(list(alerts), now)
        if a:
            self.gate.told(a, now)
        return a and a["id"]

    def test_person_once(self):
        a = alert("a", 1000, "person")
        self.assertEqual([self.told(t, a) for t in (1001, 1003, 1500)], ["a", None, None])

    def test_alerts_from_before_the_start_are_not_told(self):
        gate, old = n.Gate(), alert("a", 1000, "person")
        self.assertEqual([gate.pick([old], 1001), gate.pick([old], 1003)], [None, None])

    def test_quiet_then_again(self):
        self.assertEqual(self.told(1001, alert("a", 1000, "person")), "a")
        self.assertIsNone(self.told(1101, alert("b", 1100, "person")))
        self.assertIsNone(self.told(1190, alert("b", 1100, "person")))
        self.assertEqual(self.told(1191, alert("c", 1190, "person")), "c")

    def test_person_after_car_always_told(self):
        self.assertEqual(self.told(1001, alert("a", 1000, "car")), "a")
        self.assertEqual(self.told(1010, alert("a", 1000, "car", "person")), "a")
        self.assertIsNone(self.told(1012, alert("a", 1000, "car", "person")))
        self.assertIsNone(self.told(1020, alert("b", 1019, "car")))

    def test_internet_back_late_is_old_news(self):
        a = alert("a", 1000, "person")
        self.assertEqual(self.gate.pick([a], 1001)["id"], "a")  # sending failed: told() was not called
        self.assertEqual(self.gate.pick([a], 1100)["id"], "a")
        self.assertIsNone(self.gate.pick([a], 1122))

    def test_long_in_the_yard_before_reaching_the_gate_is_told(self):
        self.assertEqual(self.told(1600, alert("a", 1000, "person")), "a")

    def test_alert_that_ended_long_ago_is_old_news(self):
        self.assertIsNone(self.told(1600, {**alert("a", 1000, "person"), "end_time": 1010}))

    def test_across_the_street_is_told_only_at_night(self):
        self.assertIsNone(self.told(NOON, alert("a", NOON - 1, "person", zones=["gate_area"])))
        self.assertEqual(self.told(NOON + 43200, alert("b", NOON + 43199, "person", zones=["gate_area"])), "b")

    def test_crossing_the_street_after_a_long_wait_is_told(self):
        self.assertIsNone(self.told(NOON, alert("a", NOON - 1, "person", zones=["gate_area"])))
        self.assertEqual(self.told(NOON + 300, alert("a", NOON - 1, "person")), "a")

    def test_passing_car_is_not_named_but_a_waiting_motorcycle_is_told(self):
        self.assertEqual(n.labels(alert("a", 0, "person", "car", zones=["our_side"]), NOON), ["person"])
        self.assertEqual(n.labels(alert("a", 0, "person", "motorcycle", zones=["gate_area", "gate_vehicle"]), NOON), ["motorcycle"])

    def test_text_has_link_and_recording(self):
        m = n.notice(alert("x-1", 1000, "car", "person"), "t", 1000)
        self.assertEqual((m["title"], m["click"], m["priority"]), ("Pessoa e carro no portão", "http://portao.lan", 4))
        self.assertTrue(m["actions"][1]["url"].endswith("/review?id=x-1"))


unittest.main()
