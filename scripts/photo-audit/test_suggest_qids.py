import unittest
from suggest_qids import norm, valid_qid, name_match_score, extract_aliases, football_relevance, review_priority, catalog_birth_date

class QidSuggestionRulesTest(unittest.TestCase):
    def test_normalizes_accents(self):
        self.assertEqual(norm("Léo Chú"), "leo chu")

    def test_catalog_birth_date_is_preserved_without_inference(self):
        self.assertEqual(catalog_birth_date({"birth_date": "1990-02-03"}), "1990-02-03")
        self.assertEqual(catalog_birth_date({"dob": "03/02/1990"}), "03/02/1990")
        self.assertEqual(catalog_birth_date({"player_name": "Unknown Player"}), "")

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

    def test_detects_football_descriptions(self):
        self.assertEqual(football_relevance("Brazilian association football player"), "FOOTBALL_DESCRIPTION")
        self.assertEqual(football_relevance("jogador de futebol brasileiro"), "FOOTBALL_DESCRIPTION")

    def test_priority_one_requires_exact_name_and_football_description(self):
        self.assertEqual(review_priority(100, "FOOTBALL_DESCRIPTION"), "P1_FOOTBALL_AND_EXACT_NAME")
        self.assertNotEqual(review_priority(67, "FOOTBALL_DESCRIPTION"), "P1_FOOTBALL_AND_EXACT_NAME")

    def test_priority_two_covers_partial_football_or_exact_missing_description(self):
        self.assertEqual(review_priority(67, "FOOTBALL_DESCRIPTION"), "P2_REVIEW_CONTEXT")
        self.assertEqual(review_priority(100, "DESCRIPTION_MISSING"), "P2_REVIEW_CONTEXT")

    def test_priority_three_keeps_weak_or_non_football_candidates(self):
        self.assertEqual(review_priority(100, "DESCRIPTION_NOT_FOOTBALL"), "P3_WEAK_OR_NON_FOOTBALL")
        self.assertEqual(review_priority(20, "DESCRIPTION_MISSING"), "P3_WEAK_OR_NON_FOOTBALL")

    def test_flags_non_football_descriptions(self):
        self.assertEqual(football_relevance("researcher"), "DESCRIPTION_NOT_FOOTBALL")

    def test_missing_description_is_not_assumed_football(self):
        self.assertEqual(football_relevance(""), "DESCRIPTION_MISSING")

if __name__ == "__main__":
    unittest.main()
