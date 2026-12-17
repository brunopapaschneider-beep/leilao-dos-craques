#!/usr/bin/env python3
"""Merge the verified player_catalog nationality snapshot into a QID source CSV."""
import argparse
import csv
from pathlib import Path


def load_snapshot(path):
    with Path(path).open(encoding="utf-8-sig", newline="") as handle:
        rows = list(csv.DictReader(handle))
    mapping = {}
    for row in rows:
        player_id = (row.get("player_id") or "").strip()
        nationality = (row.get("catalog_nationality") or "").strip()
        if not player_id or not nationality:
            raise ValueError("Snapshot contains a missing player_id or catalog_nationality")
        if player_id in mapping:
            raise ValueError(f"Duplicate player_id in snapshot: {player_id}")
        mapping[player_id] = nationality
    return mapping


def merge(input_path, snapshot_path, output_path):
    nationality_by_id = load_snapshot(snapshot_path)
    with Path(input_path).open(encoding="utf-8-sig", newline="") as handle:
        reader = csv.DictReader(handle)
        rows = list(reader)
        columns = list(reader.fieldnames or [])
    if "player_id" not in columns:
        raise ValueError("Source CSV is missing player_id")
    if "catalog_nationality" not in columns:
        columns.append("catalog_nationality")
    missing_ids = sorted({(row.get("player_id") or "").strip() for row in rows} - set(nationality_by_id))
    if missing_ids:
        raise ValueError(f"{len(missing_ids)} source player_id values missing from catalog snapshot: {missing_ids[:10]}")
    for row in rows:
        row["catalog_nationality"] = nationality_by_id[(row.get("player_id") or "").strip()]
    with Path(output_path).open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=columns, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)
    return len(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True)
    parser.add_argument("--snapshot", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    count = merge(args.input, args.snapshot, args.output)
    print(f"Catalog nationality merged into {count} QID source rows; no database writes performed.")


if __name__ == "__main__":
    main()
