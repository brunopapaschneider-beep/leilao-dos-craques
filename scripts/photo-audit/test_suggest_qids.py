import unittest
from suggest_qids import norm, valid_qid, name_match_score, extract_aliases

class QidSuggestionRulesTest(unittest.TestCase):
    def test_normalizes_accents(self):
        self.assertEqual(norm("Léo Chú"), "leo chu")

    def test_valid_qid(self):
        self.assertTrue(valid_qid("Q123"))
        self.assertFalse(valid_qid("Q0"))
        self.assertFalse(valid_qid("123"))

    def test_longer_alias_is_not_scored_as_exact_match(self):
        score = name_match_score("Francis Amuzu", ["Amuzu"], ["Francis Apelete Amuzu"])
        self.assertGreater(score, 0)
        self.assertLess(score, 100)

    def test_exact_name_match_scores_100(self):
        self.assertEqual(name_match_score("Francis Amuzu", ["Francis Amuzu"], []), 100)

    def test_partial_match_is_not_exact(self):
        self.assertLess(name_match_score("Ricardo Silva", ["Ricardo"], []), 100)

    def test_extracts_aliases_grouped_by_language(self):
        self.assertEqual(
            extract_aliases({"pt": ["Francis Amuzu"], "en": ["Francis Apelete Amuzu"]}),
            ["Francis Amuzu", "Francis Apelete Amuzu"],
        )

    def test_extracts_empty_aliases(self):
        self.assertEqual(extract_aliases({}), [])

    def test_empty_name_has_zero_score(self):
        self.assertEqual(name_match_score("", ["Player"], []), 0)

if __name__ == "__main__":
    unittest.main()
