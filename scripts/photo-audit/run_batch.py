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

SCRIPTS = {
    "commons": ("discover_commons.py", "commons_candidates.csv"),
    "qid": ("suggest_qids.py", "qid_suggestions.csv"),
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
    if args.limit < 1 or args.retries < 1:
        print("--limit e --retries devem ser positivos.", file=sys.stderr)
        return 2
    players = players[:args.limit]
    ids = [player_id(row) for row in players]
    if any(not value for value in ids):
        print("Há jogador sem ID; corrija o CSV antes de processar.", file=sys.stderr)
        return 2
    if len(ids) != len(set(ids)):
        print("Há IDs duplicados no lote; execução bloqueada para evitar duplicidade.", file=sys.stderr)
        return 2

    digest = input_digest(source)
    checkpoint_path = Path(args.checkpoint)
    state = {"version": 1, "mode": args.mode, "input_sha256": digest,
             "processed": {}, "pending": {}}
    if checkpoint_path.is_file():
        try:
            saved = json.loads(checkpoint_path.read_text(encoding="utf-8"))
            if saved.get("version") == 1 and saved.get("mode") == args.mode and saved.get("input_sha256") == digest:
                state = saved
            else:
                print("Checkpoint incompatível com modo/CSV atual; iniciando checkpoint novo.")
        except (ValueError, OSError):
            print("Checkpoint inválido; iniciando checkpoint novo.")

    script_name, default_output = SCRIPTS[args.mode]
    script_path = Path(__file__).resolve().parent / script_name
    result_rows = []
    completed = state["processed"]
    pending = state.get("pending", {})
    for index, player in enumerate(players, 1):
        pid = player_id(player)
        if pid in completed:
            result_rows.extend(completed[pid])
            print(f"[{index}/{len(players)}] {pid}: já concluído no checkpoint")
            continue

        last_rows = []
        for attempt in range(1, args.retries + 1):
            with tempfile.TemporaryDirectory(prefix="photo-audit-") as temp_dir:
                temp = Path(temp_dir)
                one_input = temp / "one_player.csv"
                one_output = temp / default_output
                write_csv(one_input, input_columns, [player])
                command = [sys.executable, str(script_path), "--input", str(one_input),
                           "--output", str(one_output), "--limit", "1", "--delay", "0"]
                completed_process = subprocess.run(command, capture_output=True, text=True)
                if one_output.is_file():
                    _, last_rows = read_csv(one_output)
                else:
                    last_rows = [{"player_id": pid, "player_name": player.get("player_name") or player.get("name", ""),
                                  "review_status": "SEARCH_ERROR",
                                  "error": (completed_process.stderr or completed_process.stdout or "script did not create output")[:300]}]
                has_error = any(row.get("review_status") == "SEARCH_ERROR" for row in last_rows)
                if completed_process.returncode == 0 and not has_error:
                    break
            if attempt < args.retries:
                wait = min(60, 5 * (2 ** (attempt - 1)))
                print(f"{pid}: tentativa {attempt} falhou; nova tentativa em {wait}s", file=sys.stderr)
                time.sleep(wait)

        if any(row.get("review_status") == "SEARCH_ERROR" for row in last_rows):
            pending[pid] = last_rows
            print(f"[{index}/{len(players)}] {pid}: pendente após {args.retries} tentativas", file=sys.stderr)
        else:
            completed[pid] = last_rows
            pending.pop(pid, None)
        result_rows = []
        for row in players:
            key = player_id(row)
            result_rows.extend(completed.get(key, pending.get(key, [])))
        # Persist progress after every player, including failed records.
        state["processed"] = completed
        state["pending"] = pending
        save_state(checkpoint_path, state)
        write_csv(args.output, list(last_rows[0].keys()) if last_rows else [], result_rows)
        print(f"[{index}/{len(players)}] {pid}: " + ("concluído" if pid in completed else "aguardando retomada"))
        if index < len(players):
            time.sleep(max(0, args.delay))

    result_rows = []
    columns = None
    for player in players:
        pid = player_id(player)
        rows = completed.get(pid, pending.get(pid, []))
        if rows and columns is None:
            columns = list(rows[0].keys())
        result_rows.extend(rows)
    columns = columns or ["player_id", "review_status"]
    write_csv(args.output, columns, result_rows)
    state["processed"] = completed
    state["pending"] = pending
    save_state(checkpoint_path, state)
    print(f"Modo: {args.mode}; jogadores no lote: {len(players)}; concluídos: {len(completed)}; pendentes: {len(pending)}")
    print("Checkpoint e CSV atualizados após cada jogador. Nenhuma escrita no Supabase.")
    return 1 if pending else 0

if __name__ == "__main__":
    raise SystemExit(main())
