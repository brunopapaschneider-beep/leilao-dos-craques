#!/usr/bin/env python3
"""Run a resumable, read-only photo-audit batch one player at a time."""
import argparse
import csv
import hashlib
import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

TERMINAL_STATUSES = {
    "commons": {"HUMAN_REVIEW_REQUIRED", "NO_VERIFIED_COMMONS_MATCH", "NO_STRICT_NAME_MATCH"},
    "qid": {"MANUAL_IDENTITY_REVIEW_REQUIRED", "NO_WIKIDATA_SEARCH_RESULT"},
}

SCRIPTS = {
    "commons": ("discover_commons.py", "commons_candidates.csv", [
        "player_id", "player_name", "club", "wikidata_qid", "discovery_method",
        "commons_file", "commons_page_url", "image_url", "thumbnail_url", "author",
        "credit", "license", "license_url", "commons_restrictions", "restriction_review",
        "deletion_notice", "match_score", "identity_review", "license_review",
        "review_status", "error"
    ]),
    "qid": ("suggest_qids.py", "qid_suggestions.csv", [
        "player_id", "player_name", "club", "birth_date", "catalog_nationality", "candidate_qid", "candidate_label",
        "candidate_description", "candidate_aliases", "name_match_score",
        "football_relevance", "review_priority", "candidate_url", "review_status", "warning", "search_error"
    ]),
}

def player_id(row):
    return (row.get("player_id") or row.get("id") or row.get("catalog_id") or "").strip()

def input_digest(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

def read_csv(path):
    with Path(path).open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream)
        return reader.fieldnames or [], list(reader)

def write_csv(path, columns, rows):
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = target.with_suffix(target.suffix + ".tmp")
    with temporary.open("w", encoding="utf-8-sig", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=columns, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)
    temporary.replace(target)

def save_state(path, state):
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = target.with_suffix(target.suffix + ".tmp")
    temporary.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    temporary.replace(target)

def validate_checkpoint(saved, mode, digest, valid_ids):
    """Return an error string for unsafe checkpoint data; never trust its shape."""
    if not isinstance(saved, dict):
        return "checkpoint root must be a JSON object"
    if saved.get("version") != 2 or saved.get("mode") != mode or saved.get("input_sha256") != digest:
        return "checkpoint identity does not match version/mode/input"
    processed = saved.get("processed")
    pending = saved.get("pending")
    if not isinstance(processed, dict) or not isinstance(pending, dict):
        return "checkpoint processed/pending must be JSON objects"
    if set(processed).intersection(pending):
        return "checkpoint has IDs in both processed and pending"
    for section_name, section in (("processed", processed), ("pending", pending)):
        unknown = set(section) - valid_ids
        if unknown:
            return f"checkpoint {section_name} contains IDs absent from the input"
        for pid, rows in section.items():
            if not isinstance(rows, list) or not rows or any(not isinstance(row, dict) for row in rows):
                return f"checkpoint {section_name}[{pid}] must be a non-empty list of objects"
            for row in rows:
                row_pid = row.get("player_id")
                if not isinstance(row_pid, str) or row_pid.strip() != pid:
                    return f"checkpoint {section_name}[{pid}] contains a missing or mismatched player_id"
                status = row.get("review_status")
                if not isinstance(status, str):
                    return f"checkpoint {section_name}[{pid}] contains a missing or invalid review_status"
                if status != "SEARCH_ERROR" and status not in TERMINAL_STATUSES[mode]:
                    return f"checkpoint {section_name}[{pid}] contains a non-terminal review_status"
            has_search_error = any(row.get("review_status") == "SEARCH_ERROR" for row in rows)
            if section_name == "processed" and has_search_error:
                return f"checkpoint processed[{pid}] contains SEARCH_ERROR"
            if section_name == "pending" and not has_search_error:
                return f"checkpoint pending[{pid}] has no SEARCH_ERROR row"
    return None

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", choices=SCRIPTS, required=True)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--checkpoint", required=True)
    parser.add_argument("--limit", type=int, default=100)
    parser.add_argument("--delay", type=float, default=1.5)
    parser.add_argument("--retries", type=int, default=3)
    args = parser.parse_args()

    source = Path(args.input)
    if not source.is_file():
        print("CSV de entrada não encontrado: " + str(source), file=sys.stderr)
        return 2
    input_columns, players = read_csv(source)
    if not players:
        print("CSV sem jogadores.", file=sys.stderr)
        return 2
    if args.limit < 1 or args.retries < 1 or args.delay < 0:
        print("--limit e --retries devem ser positivos; --delay não pode ser negativo.", file=sys.stderr)
        return 2
    all_ids = [player_id(row) for row in players]
    if any(not value for value in all_ids):
        print("Há jogador sem ID; corrija o CSV antes de processar.", file=sys.stderr)
        return 2
    if len(all_ids) != len(set(all_ids)):
        print("Há IDs duplicados no CSV; execução bloqueada para evitar duplicidade.", file=sys.stderr)
        return 2
    valid_input_ids = set(all_ids)
    players = players[:args.limit]
    ids = [player_id(row) for row in players]

    digest = input_digest(source)
    checkpoint_path = Path(args.checkpoint)
    state = {"version": 2, "mode": args.mode, "input_sha256": digest,
             "processed": {}, "pending": {}}
    if checkpoint_path.is_file():
        try:
            saved = json.loads(checkpoint_path.read_text(encoding="utf-8"))
        except (ValueError, OSError) as exc:
            print(f"Checkpoint ilegível ({exc}); execução bloqueada para evitar perda de progresso.", file=sys.stderr)
            return 2
        if isinstance(saved, dict) and (
            saved.get("version") != 2 or saved.get("mode") != args.mode or saved.get("input_sha256") != digest
        ):
            print("Checkpoint de outra versão/modo/CSV; iniciando checkpoint novo.")
        else:
            checkpoint_error = validate_checkpoint(saved, args.mode, digest, valid_input_ids)
            if checkpoint_error:
                print("Checkpoint inconsistente: " + checkpoint_error + ". Execução bloqueada.", file=sys.stderr)
                return 2
            state = saved

    script_name, default_output, output_columns = SCRIPTS[args.mode]
    script_path = Path(__file__).resolve().parent / script_name
    completed = state["processed"]
    pending = state.get("pending", {})

    for index, player in enumerate(players, 1):
        pid = player_id(player)
        if pid in completed:
            print(f"[{index}/{len(players)}] {pid}: já concluído no checkpoint")
            continue

        last_rows = []
        for attempt in range(1, args.retries + 1):
            with tempfile.TemporaryDirectory(prefix="photo-audit-") as temp_dir:
                temp = Path(temp_dir)
                one_input = temp / "one_player.csv"
                one_output = temp / default_output
                write_csv(one_input, input_columns, [player])
                # QID performs two Wikidata requests per player (pt/en). Preserve
                # the configured minimum interval between those API requests too.
                child_delay = args.delay if args.mode == "qid" else 0
                command = [sys.executable, str(script_path), "--input", str(one_input),
                           "--output", str(one_output), "--limit", "1", "--delay", str(child_delay)]
                child = subprocess.run(command, capture_output=True, text=True)
                if one_output.is_file():
                    _, last_rows = read_csv(one_output)
                else:
                    last_rows = [{"player_id": pid,
                                  "player_name": player.get("player_name") or player.get("name", ""),
                                  "review_status": "SEARCH_ERROR",
                                  "error": (child.stderr or child.stdout or "script did not create output")[:300]}]
                # A non-zero child exit is a failed attempt even when the child
                # left a syntactically valid but incomplete CSV behind. Never let
                # partial output advance the checkpoint as completed.
                if child.returncode != 0:
                    process_error = (child.stderr or child.stdout or
                                     f"discovery script exited with code {child.returncode}").strip()
                    for row in last_rows:
                        row["review_status"] = "SEARCH_ERROR"
                        prior_error = (row.get("error") or "").strip()
                        row["error"] = (prior_error + "; " + process_error if prior_error else process_error)[:300]
                # Fail closed if a child returns rows for another player (or
                # omits the player ID). Multiple candidate rows are valid, but
                # every row must belong to the one player processed in this call.
                mismatched_rows = [
                    row for row in last_rows
                    if (row.get("player_id") or "").strip() != pid
                ]
                if mismatched_rows:
                    last_rows = [{
                        "player_id": pid,
                        "player_name": player.get("player_name") or player.get("name", ""),
                        "review_status": "SEARCH_ERROR",
                        "error": (
                            "Child output contained missing or mismatched player_id; "
                            "expected " + pid
                        )[:300],
                    }]
                invalid_status_rows = [
                    row for row in last_rows
                    if row.get("review_status") not in TERMINAL_STATUSES[args.mode]
                    and row.get("review_status") != "SEARCH_ERROR"
                ]
                if invalid_status_rows:
                    last_rows = [{
                        "player_id": pid,
                        "player_name": player.get("player_name") or player.get("name", ""),
                        "review_status": "SEARCH_ERROR",
                        "error": (
                            "Child output contained missing or non-terminal review_status: "
                            + ", ".join(sorted({str(row.get("review_status") or "MISSING") for row in invalid_status_rows}))
                        )[:300],
                    }]
                has_error = any(row.get("review_status") == "SEARCH_ERROR" for row in last_rows)
                if child.returncode == 0 and last_rows and not has_error:
                    break
            if attempt < args.retries:
                wait = min(60, 5 * (2 ** (attempt - 1)))
                print(f"{pid}: tentativa {attempt} falhou; nova tentativa em {wait}s", file=sys.stderr)
                time.sleep(wait)

        if not last_rows:
            last_rows = [{"player_id": pid, "review_status": "SEARCH_ERROR",
                          "error": "No result row returned by discovery script"}]
        if any(row.get("review_status") == "SEARCH_ERROR" for row in last_rows):
            pending[pid] = last_rows
            print(f"[{index}/{len(players)}] {pid}: pendente após {args.retries} tentativas", file=sys.stderr)
        else:
            completed[pid] = last_rows
            pending.pop(pid, None)

        state["processed"] = completed
        state["pending"] = pending
        save_state(checkpoint_path, state)
        all_rows = []
        for item in players:
            key = player_id(item)
            all_rows.extend(completed.get(key, pending.get(key, [])))
        write_csv(args.output, output_columns, all_rows)
        print(f"[{index}/{len(players)}] {pid}: " + ("concluído" if pid in completed else "aguardando retomada"))
        if index < len(players):
            time.sleep(max(0, args.delay))

    all_rows = []
    for item in players:
        key = player_id(item)
        all_rows.extend(completed.get(key, pending.get(key, [])))
    write_csv(args.output, output_columns, all_rows)
    state["processed"] = completed
    state["pending"] = pending
    save_state(checkpoint_path, state)
    print(f"Modo: {args.mode}; jogadores no lote: {len(players)}; concluídos: {len(completed)}; pendentes: {len(pending)}")
    print("Checkpoint e CSV atualizados após cada jogador. Nenhuma escrita no Supabase.")
    return 1 if pending else 0

if __name__ == "__main__":
    raise SystemExit(main())
