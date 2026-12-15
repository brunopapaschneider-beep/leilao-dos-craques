import unittest
from validate_qid_biography import qid_value, time_value, chunks

class BiographyHelpersTest(unittest.TestCase):
    def test_qid_value(self):
        self.assertEqual(qid_value({"mainsnak":{"datavalue":{"value":{"id":"Q42"}}}}),"Q42")
    def test_missing_qid_value(self):
        self.assertEqual(qid_value({}),"")
    def test_time_value(self):
        self.assertEqual(time_value({"mainsnak":{"datavalue":{"value":{"time":"+1990-02-03T00:00:00Z"}}}}),"1990-02-03")
    def test_chunks(self):
        self.assertEqual(list(chunks([1,2,3],2)),[[1,2],[3]])

if __name__=="__main__": unittest.main()
