import unittest
from copy import deepcopy
from itertools import groupby, pairwise, product

from measure import measure_all
from replay import JITTER, MODES, simulate


class Replay(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.profiles = measure_all()

    def test_same_clock_and_endpoints(self):
        for key, left, power in product(self.profiles, (True, False), (True, False)):
            with self.subTest(pack=key, left=left, power=power):
                p = self.profiles[key]
                variants = [simulate(p, 216, left, 144, power, mode, JITTER)
                            for mode in MODES if mode != "win_locked"]
                ref = variants[0]
                sign = -1 if left else 1
                speed = 50.6 * 216 / 144
                clock = [(r["t"], r["updated"], r["tick"]) for r in ref]
                self.assertTrue(all(t + 1e-10 >= u for t, u, _ in clock))
                for rows in variants:
                    self.assertEqual(clock, [(r["t"], r["updated"], r["tick"]) for r in rows])
                    self.assertEqual([k for k, _ in groupby(rows, lambda r:r["phase"])],
                                     ["start", "walk", "stop", "turn"])
                    self.assertEqual(rows[-1]["left"], not left)
                    self.assertEqual(rows[-1]["frame"], 0)
                    self.assertAlmostEqual(rows[-1]["x"], 800 + sign*speed*(2.4 + 10/30))
                    self.assertAlmostEqual(sum(abs(a["x"] - b["x"]) for a,b in pairwise(rows)),
                                           speed*(3.6 + 26/30))

    def test_alignment_only_changes_poses(self):
        for p, power in product(self.profiles.values(), (True, False)):
            def run(mode):
                return simulate(p, 144, True, 120, power, mode, JITTER)
            a, b = run("A_unaligned"), run("A_aligned")
            self.assertEqual(run("mac_current"), b if not power else a)
            self.assertEqual([r["x"] for r in a], [r["x"] for r in b])
            if not power:
                # Update 2 arrived 2 ms before the end of the first authored pose.
                self.assertEqual((a[8]["frame"], b[8]["frame"]), (0,1))
            for mode in ("B", "C"):
                rows = run(mode)
                self.assertEqual([r["frame"] for r in b], [r["frame"] for r in rows])
                for a1,b1 in pairwise(rows):
                    if (a1["clip"],a1["frame"]) == (b1["clip"],b1["frame"]):
                        self.assertAlmostEqual(a1["x"], b1["x"])

    def test_windows_uses_profile_for_both_directions(self):
        for p, left in product(self.profiles.values(), (True,False)):
            side = p["win"]["left" if left else "right"]
            sign = -1 if left else 1
            rows = simulate(p,144,left,60,False,"win_locked")
            at_walk = next(r for r in rows if r["phase"] == "walk")
            at_one = next(r for r in rows if r["phase"] == "walk" and r["frame"] == 1)
            self.assertAlmostEqual(at_one["x"] - at_walk["x"], sign*side["stride"][1]/2)
            self.assertAlmostEqual(rows[-1]["x"], 800+sign*(p["speed"]*2.4+side["stop"][10])/2)
            self.assertEqual(len({r["stance"] for r in rows if r["phase"]=="walk"}),4)

    def test_display_and_logic_are_independent(self):
        p = next(iter(self.profiles.values()))
        for low in (False,True):
            ref = None
            for hz in (60,120,144):
                rows = simulate(p,108,False,hz,low,"C")
                ticks = {r["tick"]:r["x"] for r in rows}
                self.assertEqual(list(ticks),list(range(len(ticks))))
                if ref is not None:
                    self.assertEqual(ticks,ref)
                ref = ticks
                self.assertAlmostEqual(rows[-1]["updated"], rows[-1]["tick"] / (8 if low else 30))

    def test_bad_update_offsets(self):
        p = next(iter(self.profiles.values()))
        for offsets in ([], [float("nan")], lambda i: -1):
            with self.assertRaises(ValueError):
                simulate(p,144,True,60,False,"A_aligned",offsets)

    def test_adjacent_row_is_not_a_fit_input(self):
        for p in self.profiles.values():
            edited = deepcopy(p)
            for clip in edited["clips"].values():
                for i, sample in enumerate(clip):
                    sample["check"] = 1000 + i*i
            self.assertEqual(simulate(p,216,False,144,False,"C",JITTER),
                             simulate(edited,216,False,144,False,"C",JITTER))


if __name__ == "__main__":
    unittest.main()
