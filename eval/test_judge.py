"""python3 eval/test_judge.py"""
import unittest

from judge import judge

CASES = [("visitor", "notify"), ("shadow", "quiet"), ("unsure", "report")]


class Judge(unittest.TestCase):
    def worse(self, now, before):
        return [r[0] for r in judge(CASES, now, before) if r[4]]

    def test_missed_visitor_new_false_notice_and_slowness_are_worse(self):
        before = {"visitor": 5, "shadow": None, "unsure": 3}
        self.assertEqual(self.worse({"visitor": None, "shadow": None, "unsure": None}, before), ["visitor"])
        self.assertEqual(self.worse({"visitor": 5, "shadow": 4, "unsure": 3}, before), ["shadow"])
        self.assertEqual(self.worse({"visitor": 16, "shadow": None, "unsure": 3}, before), ["visitor"])
        self.assertEqual(self.worse({"visitor": 15, "shadow": None, "unsure": 3}, before), [])

    def test_what_was_already_wrong_does_not_block(self):
        self.assertEqual(self.worse({"visitor": None, "shadow": 2, "unsure": 3}, {"visitor": None, "shadow": 2}), [])

    def test_a_new_recording_must_be_right(self):
        self.assertEqual(self.worse({"visitor": None, "shadow": 2, "unsure": 3}, {}), ["visitor", "shadow"])
        self.assertEqual(self.worse({"visitor": 50, "shadow": None, "unsure": 3}, {}), [])


unittest.main()
