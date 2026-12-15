import csv
import tempfile
import unittest
from pathlib import Path
from merge_catalog_nationality import load_snapshot, merge


class MergeCatalogNationalityTest(unittest.TestCase):
    def write_csv(self, path, rows, columns):
        with path.open("w", encoding="utf-8", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=columns)
            writer.writeheader()
            writer.writerows(rows)

    def test_merge_by_player_id_preserves_rows_and_adds_nationality(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / "source.csv"
            snapshot = root / "snapshot.csv"
            output = root / "output.csv"
            self.write_csv(source, [
                {"player_id": "p1", "player_name": "Jogador A", "candidate_qid": "Q1"},
                {"player_id": "p2", "player_name": "Jogador B", "candidate_qid": "Q2"},
            ], ["player_id", "player_name", "candidate_qid"])
            self.write_csv(snapshot, [
                {"player_id": "p1", "catalog_nationality": "Brasil"},
                {"player_id": "p2", "catalog_nationality": "Argentina"},
            ], ["player_id", "catalog_nationality"])
            self.assertEqual(merge(source, snapshot, output), 2)
            with output.open(encoding="utf-8-sig", newline="") as handle:
                rows = list(csv.DictReader(handle))
            self.assertEqual([r["catalog_nationality"] for r in rows], ["Brasil", "Argentina"])
            self.assertEqual([r["candidate_qid"] for r in rows], ["Q1", "Q2"])

    def test_missing_catalog_player_fails_closed(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source, snapshot, output = root / "s.csv", root / "n.csv", root / "o.csv"
            self.write_csv(source, [{"player_id": "missing"}], ["player_id"])
            self.write_csv(snapshot, [{"player_id": "p1", "catalog_nationality": "Brasil"}],
                           ["player_id", "catalog_nationality"])
            with self.assertRaisesRegex(ValueError, "missing from catalog snapshot"):
                merge(source, snapshot, output)

    def test_duplicate_snapshot_id_fails_closed(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "snapshot.csv"
            self.write_csv(path, [
                {"player_id": "p1", "catalog_nationality": "Brasil"},
                {"player_id": "p1", "catalog_nationality": "Argentina"},
            ], ["player_id", "catalog_nationality"])
            with self.assertRaisesRegex(ValueError, "Duplicate player_id"):
                load_snapshot(path)


if __name__ == "__main__":
    unittest.main()
