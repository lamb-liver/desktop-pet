import math
import unittest

from PIL import Image

from measure import HERE, measure, measure_all, read_json, shoe


class ContactTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.observations = measure_all()

    def test_source_frames_and_full_height(self):
        self.assertEqual(set(self.observations), {"dereqina", "phoenix-fantasy"})
        for pack in self.observations.values():
            self.assertEqual(len(pack["clips"]), 6)
            self.assertEqual(sum(map(len, pack["clips"].values())), 120)
            for rows in pack["clips"].values():
                for row in rows:
                    self.assertEqual(row["bottom"], pack["height"] - 10)
                    self.assertTrue(0 < row["head"] < pack["width"])
                    self.assertEqual(row["foot"] is None, row["stance"] is None)
                    self.assertEqual(row["check"] is None, row["stance"] is None)

    def test_contact_windows_and_adjacent_row(self):
        total = 0
        for name, pack in self.observations.items():
            for clip, frames in pack["clips"].items():
                right = clip.startswith("right")
                side = pack["win"]["right" if right else "left"]
                reference = side["stop" if clip.endswith("stop") else "stride"]
                intervals = {f["stance"] for f in frames if f["stance"] is not None}
                self.assertEqual(len(intervals), 2 if clip.endswith("walk") else 1)
                for number in intervals:
                    sample = [f for f in frames if f["stance"] == number]
                    total += len(sample)
                    for i, frame in enumerate(sample):
                        for key, tolerance in (("foot", 0), ("check", 1)):
                            x = (frame[key] - sample[0][key]) * (-1 if right else 1)
                            self.assertLessEqual(abs(x - reference[i]), tolerance,
                                                 (name, clip, i, key))
        self.assertEqual(total, 150)

    def test_missing_or_clipped_sole_rejected(self):
        mask = Image.new("L", (20, 2), 0)
        for value in (0, 1):
            mask.putpixel((0, 1), value)
            with self.assertRaises(ValueError):
                shoe(mask, 1, 3, False, False)

    def test_wrong_pack_and_overlapping_stance_rejected(self):
        p = read_json(HERE / "profiles.json")["dereqina"]
        with self.assertRaisesRegex(ValueError, "wrong pack"):
            measure("other", p)
        p["stances"]["start"] = [[4, 10], [9, 12]]
        with self.assertRaisesRegex(ValueError, "invalid support"):
            measure("dereqina", p)

    def test_speed_reference(self):
        # Pinned to the two calibrated profiles in shared/gait_profiles.hpp.
        self.assertEqual(self.observations["dereqina"]["speed"], 101.2)
        self.assertTrue(math.isclose(self.observations["phoenix-fantasy"]["speed"],
                                     118.9954 * 15 / 18, abs_tol=1e-10))


if __name__ == "__main__":
    unittest.main()
