import unittest
from discover_commons import identity_score, license_status, valid_qid, identity_label, restriction_status

class PhotoAuditRulesTest(unittest.TestCase):
    def test_noncommercial_license_is_blocked(self):
        self.assertEqual(
            license_status("CC BY-NC 4.0", "https://creativecommons.org/licenses/by-nc/4.0/"),
            "LICENSE_REVIEW_BLOCKED",
        )

    def test_no_derivatives_license_is_blocked(self):
        self.assertEqual(
            license_status("CC BY-ND 4.0", "https://creativecommons.org/licenses/by-nd/4.0/"),
            "LICENSE_REVIEW_BLOCKED",
        )

    def test_attribution_license_is_candidate(self):
        self.assertEqual(
            license_status("CC BY 4.0", "https://creativecommons.org/licenses/by/4.0/"),
            "LICENSE_CANDIDATE_ALLOWED",
        )

    def test_cc0_is_candidate(self):
        self.assertEqual(license_status("CC0 1.0", ""), "LICENSE_CANDIDATE_ALLOWED")

    def test_single_token_name_is_rejected(self):
        accepted = identity_score("Gustavo", "América-MG", "Gustavo jogador.jpg")[2]
        self.assertFalse(accepted)

    def test_category_candidate_label_is_distinct(self):
        self.assertEqual(identity_label("COMMONS_CATEGORY_QID"), "COMMONS_CATEGORY_QID_MATCH_REVIEW_CONTEXT")

    def test_p180_candidate_label(self):
        self.assertEqual(identity_label("COMMONS_P180"), "COMMONS_P180_QID_MATCH_REVIEW_CONTEXT")

    def test_personality_rights_restriction_is_flagged(self):
        self.assertEqual(restriction_status("personality"), "PERSONALITY_RIGHTS_REVIEW_REQUIRED")

    def test_empty_restrictions_are_reported(self):
        self.assertEqual(restriction_status(""), "NO_RESTRICTION_METADATA")

    def test_valid_wikidata_qid(self):
        self.assertTrue(valid_qid("Q12345"))

    def test_invalid_wikidata_qid(self):
        self.assertFalse(valid_qid("12345"))
        self.assertFalse(valid_qid("Q0"))

    def test_full_name_title_is_only_candidate(self):
        accepted = identity_score("Lucas Veríssimo", "Benfica", "Lucas Veríssimo 2023.png")[2]
        self.assertTrue(accepted)

if __name__ == "__main__":
    unittest.main()
