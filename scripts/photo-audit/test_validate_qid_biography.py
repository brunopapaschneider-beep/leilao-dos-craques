import unittest
from validate_qid_biography import qid_value, time_value, chunks, birth_date_quality, normalize_catalog_birth_date, compare_birth_dates, compare_nationality, compare_reference_birth_date, monolingual_claim_values, entity_aliases

class BiographyHelpersTest(unittest.TestCase):
    def test_qid_value(self):
        self.assertEqual(qid_value({"mainsnak":{"datavalue":{"value":{"id":"Q42"}}}}),"Q42")
    def test_missing_qid_value(self):
        self.assertEqual(qid_value({}),"")
    def test_time_value(self):
        self.assertEqual(time_value({"mainsnak":{"datavalue":{"value":{"time":"+1990-02-03T00:00:00Z"}}}}),"1990-02-03")
    def test_birth_date_quality_single(self):
        self.assertEqual(birth_date_quality(["1990-02-03"]), "SINGLE_FULL_DATE")
    def test_birth_date_quality_compatible_partial(self):
        self.assertEqual(birth_date_quality(["2000-04-00", "2000-04-20"]), "PARTIAL_AND_FULL_COMPATIBLE")
    def test_birth_date_quality_conflict(self):
        self.assertEqual(birth_date_quality(["1996-12-29", "1997-12-29"]), "CONFLICTING_FULL_DATES")
    def test_birth_date_quality_missing(self):
        self.assertEqual(birth_date_quality([]), "MISSING")
    def test_normalize_catalog_date_br(self):
        self.assertEqual(normalize_catalog_birth_date("03/02/1990"), "1990-02-03")
    def test_compare_exact_match(self):
        self.assertEqual(compare_birth_dates("03/02/1990", ["1990-02-03"], "SINGLE_FULL_DATE"), "EXACT_MATCH")
    def test_compare_partial_compatible(self):
        self.assertEqual(compare_birth_dates("1990-02-03", ["1990-02-00"], "PARTIAL_DATE_ONLY"), "PARTIAL_COMPATIBLE")
    def test_compare_mismatch(self):
        self.assertEqual(compare_birth_dates("1990-02-03", ["1991-02-03"], "SINGLE_FULL_DATE"), "MISMATCH")
    def test_compare_conflicting_wikidata(self):
        self.assertEqual(compare_birth_dates("1990-02-03", ["1990-02-03","1991-02-03"], "CONFLICTING_FULL_DATES"), "WIKIDATA_DATE_CONFLICT")
    def test_compare_catalog_missing(self):
        self.assertEqual(compare_birth_dates("", ["1990-02-03"], "SINGLE_FULL_DATE"), "CATALOG_DATE_MISSING")
    def test_reference_birth_date_exact_match_is_separate(self):
        self.assertEqual(compare_reference_birth_date("1990-02-03", ["1990-02-03"], "SINGLE_FULL_DATE"), "REFERENCE_EXACT_MATCH")

    def test_reference_birth_date_mismatch_is_separate(self):
        self.assertEqual(compare_reference_birth_date("1990-02-03", ["1991-02-03"], "SINGLE_FULL_DATE"), "REFERENCE_MISMATCH")

    def test_reference_birth_date_missing_is_explicit(self):
        self.assertEqual(compare_reference_birth_date("", ["1990-02-03"], "SINGLE_FULL_DATE"), "REFERENCE_DATE_MISSING")
    def test_nationality_exact_match_normalizes_accents(self):
        self.assertEqual(compare_nationality("Brasil", ["Brasil"]), "EXACT_TEXT_MATCH")
        self.assertEqual(compare_nationality("Brasil", ["Brasil", "Brazil"]), "EXACT_TEXT_MATCH")

    def test_nationality_missing_catalog_value(self):
        self.assertEqual(compare_nationality("", ["Brasil"]), "CATALOG_NATIONALITY_MISSING")

    def test_nationality_missing_wikidata_value(self):
        self.assertEqual(compare_nationality("Brasil", []), "WIKIDATA_NATIONALITY_MISSING")

    def test_nationality_nonmatching_label_is_not_inferred(self):
        self.assertEqual(compare_nationality("Brasil", ["Brazilian"]), "NO_EXACT_TEXT_MATCH")

    def test_explicit_denmark_country_alias(self):
        self.assertEqual(compare_nationality("Dinamarca", ["Reino da Dinamarca"]), "EXPLICIT_COUNTRY_ALIAS_MATCH")
        self.assertEqual(compare_nationality("Dinamarca", ["Kingdom of Denmark"]), "EXPLICIT_COUNTRY_ALIAS_MATCH")

    def test_nationality_explicit_demonym_can_match(self):
        self.assertEqual(compare_nationality("Brazilian", ["Brasil", "Brazilian"]), "EXACT_TEXT_MATCH")

    def test_monolingual_demonym_claims_pt_en_only(self):
        entity={"claims":{"P1549":[
            {"mainsnak":{"datavalue":{"value":{"text":"Brasileiro","language":"pt"}}}},
            {"mainsnak":{"datavalue":{"value":{"text":"Brazilian","language":"en"}}}},
            {"mainsnak":{"datavalue":{"value":{"text":"Brésilien","language":"fr"}}}},
        ]}}
        self.assertEqual(monolingual_claim_values(entity,"P1549"),["Brasileiro","Brazilian"])

    def test_monolingual_demonym_missing_claims(self):
        self.assertEqual(monolingual_claim_values({}, "P1549"), [])

    def test_explicit_country_aliases_pt_en(self):
        entity={"aliases":{
            "pt":[{"language":"pt","value":"Dinamarca"}],
            "en":[{"language":"en","value":"Denmark"}],
            "fr":[{"language":"fr","value":"Danemark"}],
        }}
        self.assertEqual(entity_aliases(entity), ["Dinamarca","Denmark"])

    def test_chunks(self):
        self.assertEqual(list(chunks([1,2,3],2)),[[1,2],[3]])

if __name__=="__main__": unittest.main()
