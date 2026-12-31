"""python3 notify/test_notify.py"""
import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location("n", pathlib.Path(__file__).with_name("gate-notify.py"))
n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(n)


def alert(i, start, *objects):
    return {"id": i, "start_time": start, "data": {"objects": list(objects)}}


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

    def test_text_has_link_and_recording(self):
        m = n.notice(alert("x-1", 1000, "car", "person-verified"), "t", 1000)
        self.assertEqual((m["title"], m["click"], m["priority"]), ("Pessoa e carro no portão", "http://portao.lan", 4))
        self.assertTrue(m["actions"][1]["url"].endswith("/review?id=x-1"))


unittest.main()
