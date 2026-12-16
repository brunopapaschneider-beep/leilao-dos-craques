import tempfile
import unittest
from pathlib import Path
from run_batch import input_digest, player_id, read_csv, save_state, write_csv, SCRIPTS

class ResumableBatchHelpersTest(unittest.TestCase):
    def test_checkpoint_rejects_invalid_processed_pending_types(self):
        from run_batch import validate_checkpoint
        saved = {
            "version": 2, "mode": "commons", "input_sha256": "digest",
            "processed": [], "pending": {},
        }
        self.assertIn(
            "must be JSON objects",
            validate_checkpoint(saved, "commons", "digest", {"p1"}),
        )

    def test_checkpoint_rejects_non_string_player_id_and_nonterminal_processed_status(self):
        from run_batch import validate_checkpoint
        saved = {
            "version": 2, "mode": "commons", "input_sha256": "digest",
            "processed": {"p1": [{"player_id": 1, "review_status": "HUMAN_REVIEW_REQUIRED"}]},
            "pending": {},
        }
        self.assertIn(
            "missing or mismatched player_id",
            validate_checkpoint(saved, "commons", "digest", {"p1"}),
        )
        saved["processed"]["p1"][0]["player_id"] = "p1"
        saved["processed"]["p1"][0]["review_status"] = "INPUT_MISSING_ID_OR_NAME"
        self.assertIn(
            "non-terminal review_status",
            validate_checkpoint(saved, "commons", "digest", {"p1"}),
        )

    def test_checkpoint_rejects_player_id_mismatch_and_overlap(self):
        from run_batch import validate_checkpoint
        saved = {
            "version": 2, "mode": "commons", "input_sha256": "digest",
            "processed": {"p1": [{"player_id": "p2", "review_status": "NO_MATCH"}]},
            "pending": {},
        }
        self.assertIn(
            "mismatched player_id",
            validate_checkpoint(saved, "commons", "digest", {"p1", "p2"}),
        )
        saved["processed"] = {"p1": [{"player_id": "p1", "review_status": "NO_MATCH"}]}
        saved["pending"] = {"p1": [{"player_id": "p1", "review_status": "SEARCH_ERROR"}]}
        self.assertIn(
            "both processed and pending",
            validate_checkpoint(saved, "commons", "digest", {"p1"}),
        )

    def test_qid_output_keeps_catalog_birth_date_and_nationality(self):
        self.assertIn("birth_date", SCRIPTS["qid"][2])
        self.assertIn("catalog_nationality", SCRIPTS["qid"][2])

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


    def test_checkpoint_with_players_beyond_current_limit_remains_valid(self):
        import csv
        import json
        import sys
        from unittest.mock import patch
        import run_batch

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "players.csv"
            output = root / "results.csv"
            checkpoint = root / "checkpoint.json"
            with source.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.DictWriter(stream, fieldnames=["id", "player_name", "club"])
                writer.writeheader()
                writer.writerows([
                    {"id": "p1", "player_name": "Player One", "club": "Club A"},
                    {"id": "p2", "player_name": "Player Two", "club": "Club B"},
                ])
            run_batch.save_state(checkpoint, {
                "version": 2,
                "mode": "commons",
                "input_sha256": run_batch.input_digest(source),
                "processed": {
                    "p2": [{
                        "player_id": "p2",
                        "player_name": "Player Two",
                        "review_status": "HUMAN_REVIEW_REQUIRED",
                    }]
                },
                "pending": {},
            })

            def fake_child(command, capture_output, text):
                output_path = Path(command[command.index("--output") + 1])
                with output_path.open("w", encoding="utf-8-sig", newline="") as stream:
                    writer = csv.DictWriter(stream, fieldnames=run_batch.SCRIPTS["commons"][2])
                    writer.writeheader()
                    writer.writerow({
                        "player_id": "p1",
                        "player_name": "Player One",
                        "review_status": "HUMAN_REVIEW_REQUIRED",
                    })
                return type("Completed", (), {"returncode": 0, "stdout": "", "stderr": ""})()

            args = [
                "run_batch.py", "--mode", "commons", "--input", str(source),
                "--output", str(output), "--checkpoint", str(checkpoint),
                "--limit", "1", "--delay", "0", "--retries", "1",
            ]
            with patch.object(sys, "argv", args), patch.object(run_batch.subprocess, "run", side_effect=fake_child), patch.object(run_batch.time, "sleep"):
                self.assertEqual(run_batch.main(), 0)

            saved = json.loads(checkpoint.read_text(encoding="utf-8"))
            self.assertEqual(set(saved["processed"]), {"p1", "p2"})
            self.assertEqual(saved["pending"], {})

    def test_runner_resumes_only_pending_players_after_interruption(self):
        import csv
        import json
        import sys
        from unittest.mock import patch
        import run_batch

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "players.csv"
            output = root / "results.csv"
            checkpoint = root / "checkpoint.json"
            with source.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.DictWriter(stream, fieldnames=["id", "player_name", "club"])
                writer.writeheader()
                writer.writerows([
                    {"id": "p1", "player_name": "Player One", "club": "Club A"},
                    {"id": "p2", "player_name": "Player Two", "club": "Club B"},
                ])

            calls = []
            def fake_child(command, capture_output, text):
                input_path = Path(command[command.index("--input") + 1])
                output_path = Path(command[command.index("--output") + 1])
                with input_path.open(encoding="utf-8-sig", newline="") as stream:
                    player = next(csv.DictReader(stream))
                pid = player["id"]
                calls.append(pid)
                failed = pid == "p2" and len(calls) == 2
                columns = run_batch.SCRIPTS["commons"][2]
                row = {
                    "player_id": pid,
                    "player_name": player["player_name"],
                    "review_status": "SEARCH_ERROR" if failed else "HUMAN_REVIEW_REQUIRED",
                }
                with output_path.open("w", encoding="utf-8-sig", newline="") as stream:
                    writer = csv.DictWriter(stream, fieldnames=columns)
                    writer.writeheader()
                    writer.writerow(row)
                return type("Completed", (), {
                    "returncode": 1 if failed else 0,
                    "stdout": "",
                    "stderr": "temporary error" if failed else "",
                })()

            args = [
                "run_batch.py", "--mode", "commons", "--input", str(source),
                "--output", str(output), "--checkpoint", str(checkpoint),
                "--limit", "2", "--delay", "0", "--retries", "1",
            ]
            with patch.object(sys, "argv", args), patch.object(run_batch.subprocess, "run", side_effect=fake_child), patch.object(run_batch.time, "sleep"):
                self.assertEqual(run_batch.main(), 1)

            saved = json.loads(checkpoint.read_text(encoding="utf-8"))
            self.assertEqual(set(saved["processed"]), {"p1"})
            self.assertEqual(set(saved["pending"]), {"p2"})
            self.assertEqual(calls, ["p1", "p2"])

            with patch.object(sys, "argv", args), patch.object(run_batch.subprocess, "run", side_effect=fake_child), patch.object(run_batch.time, "sleep"):
                self.assertEqual(run_batch.main(), 0)

            saved = json.loads(checkpoint.read_text(encoding="utf-8"))
            self.assertEqual(set(saved["processed"]), {"p1", "p2"})
            self.assertEqual(saved["pending"], {})
            self.assertEqual(calls, ["p1", "p2", "p2"])
            _, rows = run_batch.read_csv(output)
            self.assertEqual({row["player_id"] for row in rows}, {"p1", "p2"})

    def test_runner_does_not_complete_partial_output_after_nonzero_exit(self):
        import csv
        import json
        import sys
        from unittest.mock import patch
        import run_batch

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "players.csv"
            output = root / "results.csv"
            checkpoint = root / "checkpoint.json"
            with source.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.DictWriter(stream, fieldnames=["id", "player_name", "club"])
                writer.writeheader()
                writer.writerow({"id": "p1", "player_name": "Player One", "club": "Club A"})

            def fake_child(command, capture_output, text):
                output_path = Path(command[command.index("--output") + 1])
                columns = run_batch.SCRIPTS["commons"][2]
                # Simulate a child that writes a plausible partial result but then
                # exits unsuccessfully. The runner must not checkpoint it as done.
                with output_path.open("w", encoding="utf-8-sig", newline="") as stream:
                    writer = csv.DictWriter(stream, fieldnames=columns)
                    writer.writeheader()
                    writer.writerow({
                        "player_id": "p1",
                        "player_name": "Player One",
                        "review_status": "HUMAN_REVIEW_REQUIRED",
                    })
                return type("Completed", (), {
                    "returncode": 1,
                    "stdout": "",
                    "stderr": "late failure after partial output",
                })()

            args = [
                "run_batch.py", "--mode", "commons", "--input", str(source),
                "--output", str(output), "--checkpoint", str(checkpoint),
                "--limit", "1", "--delay", "0", "--retries", "1",
            ]
            with patch.object(sys, "argv", args), patch.object(run_batch.subprocess, "run", side_effect=fake_child), patch.object(run_batch.time, "sleep"):
                self.assertEqual(run_batch.main(), 1)

            saved = json.loads(checkpoint.read_text(encoding="utf-8"))
            self.assertEqual(saved["processed"], {})
            self.assertEqual(set(saved["pending"]), {"p1"})
            self.assertEqual(saved["pending"]["p1"][0]["review_status"], "SEARCH_ERROR")
            self.assertIn("late failure after partial output", saved["pending"]["p1"][0]["error"])

    def test_runner_keeps_nonterminal_input_error_pending(self):
        import csv
        import json
        import sys
        from unittest.mock import patch
        import run_batch

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "players.csv"
            output = root / "results.csv"
            checkpoint = root / "checkpoint.json"
            with source.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.DictWriter(stream, fieldnames=["id", "player_name", "club"])
                writer.writeheader()
                writer.writerow({"id": "p1", "player_name": "", "club": "Club A"})

            def fake_child(command, capture_output, text):
                output_path = Path(command[command.index("--output") + 1])
                columns = run_batch.SCRIPTS["commons"][2]
                with output_path.open("w", encoding="utf-8-sig", newline="") as stream:
                    writer = csv.DictWriter(stream, fieldnames=columns)
                    writer.writeheader()
                    writer.writerow({
                        "player_id": "p1",
                        "player_name": "",
                        "review_status": "INPUT_MISSING_ID_OR_NAME",
                    })
                return type("Completed", (), {"returncode": 0, "stdout": "", "stderr": ""})()

            args = [
                "run_batch.py", "--mode", "commons", "--input", str(source),
                "--output", str(output), "--checkpoint", str(checkpoint),
                "--limit", "1", "--delay", "0", "--retries", "1",
            ]
            with patch.object(sys, "argv", args), patch.object(run_batch.subprocess, "run", side_effect=fake_child), patch.object(run_batch.time, "sleep"):
                self.assertEqual(run_batch.main(), 1)

            saved = json.loads(checkpoint.read_text(encoding="utf-8"))
            self.assertEqual(saved["processed"], {})
            self.assertEqual(set(saved["pending"]), {"p1"})
            self.assertEqual(saved["pending"]["p1"][0]["review_status"], "SEARCH_ERROR")
            self.assertIn("non-terminal review_status", saved["pending"]["p1"][0]["error"])

    def test_runner_rejects_output_for_another_player_id(self):
        import csv
        import json
        import sys
        from unittest.mock import patch
        import run_batch

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "players.csv"
            output = root / "results.csv"
            checkpoint = root / "checkpoint.json"
            with source.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.DictWriter(stream, fieldnames=["id", "player_name", "club"])
                writer.writeheader()
                writer.writerow({"id": "expected-p1", "player_name": "Player One", "club": "Club A"})

            def fake_child(command, capture_output, text):
                output_path = Path(command[command.index("--output") + 1])
                columns = run_batch.SCRIPTS["commons"][2]
                with output_path.open("w", encoding="utf-8-sig", newline="") as stream:
                    writer = csv.DictWriter(stream, fieldnames=columns)
                    writer.writeheader()
                    writer.writerow({
                        "player_id": "wrong-p2",
                        "player_name": "Player Two",
                        "review_status": "HUMAN_REVIEW_REQUIRED",
                    })
                return type("Completed", (), {"returncode": 0, "stdout": "", "stderr": ""})()

            args = [
                "run_batch.py", "--mode", "commons", "--input", str(source),
                "--output", str(output), "--checkpoint", str(checkpoint),
                "--limit", "1", "--delay", "0", "--retries", "1",
            ]
            with patch.object(sys, "argv", args), patch.object(run_batch.subprocess, "run", side_effect=fake_child), patch.object(run_batch.time, "sleep"):
                self.assertEqual(run_batch.main(), 1)

            saved = json.loads(checkpoint.read_text(encoding="utf-8"))
            self.assertEqual(saved["processed"], {})
            self.assertEqual(set(saved["pending"]), {"expected-p1"})
            self.assertEqual(saved["pending"]["expected-p1"][0]["review_status"], "SEARCH_ERROR")
            self.assertIn("mismatched player_id", saved["pending"]["expected-p1"][0]["error"])

if __name__ == "__main__":
    unittest.main()
