import unittest
from validate_qid_biography import qid_value, time_value, chunks, birth_date_quality

class BiographyHelpersTest(unittest.TestCase):
    def test_qid_value(self):
        self.assertEqual(qid_value({"mainsnak":{"datavalue":{"value":{"id":"Q42"}}}}),"Q42")
    def test_missing_qid_value(self):
        self.assertEqual(qid_value({}),"")
    def test_time_value(self):
        self.assertEqual(time_value({"mainsnak":{"datavalue":{"value":{"time":"+1990-02-03T00:00:00Z"}}}}),"1990-02-03")
    def test_birth_date_quality_single(self):\n        self.assertEqual(birth_date_quality(["1990-02-03"]), "SINGLE_FULL_DATE")\n    def test_birth_date_quality_compatible_partial(self):\n        self.assertEqual(birth_date_quality(["2000-04-00", "2000-04-20"]), "PARTIAL_AND_FULL_COMPATIBLE")\n    def test_birth_date_quality_conflict(self):\n        self.assertEqual(birth_date_quality(["1996-12-29", "1997-12-29"]), "CONFLICTING_FULL_DATES")\n    def test_birth_date_quality_missing(self):\n        self.assertEqual(birth_date_quality([]), "MISSING")\n    def test_chunks(self):
        self.assertEqual(list(chunks([1,2,3],2)),[[1,2],[3]])

if __name__=="__main__": unittest.main()
