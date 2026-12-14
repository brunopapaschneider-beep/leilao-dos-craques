import tempfile
import unittest
from pathlib import Path
from run_batch import input_digest, player_id, read_csv, save_state, write_csv

class ResumableBatchHelpersTest(unittest.TestCase):
    def test_player_id_accepts_catalog_aliases(self):
        self.assertEqual(player_id({"id": "p-1"}), "p-1")
        self.assertEqual(player_id({"player_id": "p-2"}), "p-2")

    def test_input_digest_changes_when_csv_changes(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "players.csv"
            path.write_text("id,player_name\np1,One\n", encoding="utf-8")
            first = input_digest(path)
            path.write_text("id,player_name\np2,Two\n", encoding="utf-8")
            self.assertNotEqual(first, input_digest(path))

    def test_checkpoint_is_valid_json_and_round_trips(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "state" / "checkpoint.json"
            state = {"version": 1, "mode": "commons", "processed": {"p1": []}}
            save_state(path, state)
            import json
            self.assertEqual(json.loads(path.read_text(encoding="utf-8")), state)

    def test_csv_write_read_round_trip(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "out.csv"
            rows = [{"player_id": "p1", "review_status": "NO_MATCH"}]
            write_csv(path, ["player_id", "review_status"], rows)
            columns, loaded = read_csv(path)
            self.assertEqual(columns, ["player_id", "review_status"])
            self.assertEqual(loaded, rows)

if __name__ == "__main__":
    unittest.main()
