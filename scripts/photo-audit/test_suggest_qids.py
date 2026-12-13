import unittest
from suggest_qids import norm, valid_qid, name_match_score

class QidSuggestionRulesTest(unittest.TestCase):
    def test_normalizes_accents(self):
        self.assertEqual(norm("Léo Chú"), "leo chu")

    def test_valid_qid(self):
        self.assertTrue(valid_qid("Q123"))
        self.assertFalse(valid_qid("Q0"))
        self.assertFalse(valid_qid("123"))

    def test_exact_alias_match(self):
        self.assertEqual(name_match_score("Francis Amuzu", ["Amuzu"], ["Francis Apelete Amuzu"]), 100)

    def test_partial_match_is_not_exact(self):
        self.assertLess(name_match_score("Ricardo Silva", ["Ricardo"], []), 100)

    def test_empty_name_has_zero_score(self):
        self.assertEqual(name_match_score("", ["Player"], []), 0)

if __name__ == "__main__":
    unittest.main()
