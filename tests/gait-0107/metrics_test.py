import unittest
from metrics import projected, summary
from measure import measure_all
from replay import simulate, JITTER
from metrics import analyze


class MeasureTests(unittest.TestCase):
    def test_repeated_display_and_contact_switch(self):
        points = [dict(foot=x,check=x+1,head=10,bottom=50) for x in (15,17,2,4)]
        profile = dict(width=100,clips=dict(walk=points))
        # A stationary world-space contact followed by a different planted foot.
        data = [dict(x=x,t=i/60,tick=i,clip="walk",frame=f,stance=f//2)
                for i,(x,f) in enumerate([(50,0),(49,0),(48,1),(47,2),(45,3)])]
        v=summary(list(projected(profile,100,data)),5/60)
        self.assertEqual(v["contacts"],2)
        self.assertEqual(v["check_pt"],1)
        self.assertEqual(v["travel_pt"],5)
        self.assertAlmostEqual(v["max_hold_ms"],1000/30)

    def test_complete_loops_and_matched_controls(self):
        for profile in measure_all().values():
            for power in [True,False]:
                for left in [True,False]:
                    def sample(mode):
                        data=simulate(profile,216,left,120,power,mode,jitter=JITTER)
                        return analyze(list(projected(profile,216,data)),120)
                    current=sample("mac_current")
                    ref="A_aligned" if not power else "A_unaligned"
                    self.assertEqual(current,sample(ref))
                    self.assertEqual(current["walk"]["contacts"],4)
                    for mode in ["A_aligned","B","C"]:
                        other=sample(mode)
                        self.assertAlmostEqual(sum(m["travel_pt"] for m in other.values()),
                                               sum(m["travel_pt"] for m in current.values()))
                        self.assertEqual(current["walk"]["duration_s"],other["walk"]["duration_s"])

    def test_no_false_zero(self):
        row=dict(t=0,clip="walk",frame=1,x=0,head_x=0,tick=0,stance=None)
        self.assertIsNone(summary([row],1/60)["drift_pt"])
        with self.assertRaises(ValueError):
            summary([row,row],1/60)


if __name__=="__main__":
    unittest.main()
