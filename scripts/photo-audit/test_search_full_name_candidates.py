import csv
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from search_full_name_candidates import search_full_names


class SearchFullNameCandidatesTests(unittest.TestCase):
    def test_deduplicates_qids_across_languages_and_preserves_reference(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "source.csv"
            output = Path(tmp) / "output.csv"
            with source.open("w", encoding="utf-8", newline="") as handle:
                writer = csv.DictWriter(handle, fieldnames=[
                    "player_id", "player_name", "club", "reference_full_name",
                    "reference_birth_date", "reference_source", "reference_source_url",
                    "catalog_nationality",
                ])
                writer.writeheader()
                writer.writerow({
                    "player_id": "player-1",
                    "player_name": "Jota",
                    "club": "Athletic Club",
                    "reference_full_name": "João Victor Broad Moreira Guimaraes",
                    "reference_birth_date": "2004-02-06",
                    "reference_source": "CBF",
                    "reference_source_url": "https://example.test/source",
                    "catalog_nationality": "Brasil",
                })
            payload = {"search": [{
                "id": "Q123",
                "label": "João Victor Broad Moreira Guimaraes",
                "description": "Brazilian footballer",
                "concepturi": "https://www.wikidata.org/entity/Q123",
                "match": {"text": "João Victor Broad Moreira Guimaraes"},
            }]}
            with patch("search_full_name_candidates.api", side_effect=[payload, payload]) as api_mock, patch("search_full_name_candidates.time.sleep"):
                result = search_full_names(source, output, delay=0, limit=10)
            self.assertEqual(api_mock.call_count, 2)
            self.assertEqual([call.args[0]["language"] for call in api_mock.call_args_list], ["pt", "en"])
            self.assertEqual(len(result), 1)
            self.assertEqual(result[0]["candidate_qid"], "Q123")
            self.assertEqual(result[0]["review_priority"], "P2_REVIEW_CONTEXT")
            self.assertEqual(result[0]["reference_birth_date"], "2004-02-06")
            with output.open(encoding="utf-8-sig", newline="") as handle:
                saved = list(csv.DictReader(handle))
            self.assertEqual(len(saved), 1)
            self.assertEqual(saved[0]["reference_source"], "CBF")

    def test_empty_search_results_produce_header_only_csv(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "source.csv"
            output = Path(tmp) / "output.csv"
            with source.open("w", encoding="utf-8", newline="") as handle:
                writer = csv.DictWriter(handle, fieldnames=["player_id", "reference_full_name"])
                writer.writeheader()
                writer.writerow({"player_id": "player-2", "reference_full_name": "Unknown Full Name"})
            with patch("search_full_name_candidates.api", return_value={"search": []}), patch("search_full_name_candidates.time.sleep"):
                result = search_full_names(source, output, delay=0, limit=10)
            self.assertEqual(result, [])
            with output.open(encoding="utf-8-sig", newline="") as handle:
                self.assertEqual(list(csv.DictReader(handle)), [])


if __name__ == "__main__":
    unittest.main()
