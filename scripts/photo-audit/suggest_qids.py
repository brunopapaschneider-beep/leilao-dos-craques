#!/usr/bin/env python3
"""Suggest Wikidata entities for manual review. Never edits the source CSV."""
import argparse
import csv
import json
import re
import time
import unicodedata
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://www.wikidata.org/w/api.php"
UA = "LeilaoDosCraquesQidReview/1.0 (read-only identity research)"

def norm(value):
    value = unicodedata.normalize("NFKD", value or "")
    value = "".join(c for c in value if not unicodedata.combining(c))
    return re.sub(r"[^a-z0-9]+", " ", value.lower()).strip()

def valid_qid(value):
    return bool(re.fullmatch(r"Q[1-9][0-9]*", (value or "").strip().upper()))

def extract_aliases(raw):
    """Wikidata wbsearchentities returns aliases grouped by language."""
    if isinstance(raw, dict):
        values = []
        for language_values in raw.values():
            if isinstance(language_values, list):
                values.extend(x for x in language_values if isinstance(x, str))
        return values
    if isinstance(raw, list):
        return [x for x in raw if isinstance(x, str)]
    return []

def name_match_score(player_name, labels, aliases):
    target = norm(player_name)
    names = [norm(x) for x in [*labels, *aliases] if x]
    if not target or not names:
        return 0
    if target in names:
        return 100
    target_tokens = set(target.split())
    return max((round(100 * len(target_tokens & set(n.split())) / max(1, len(target_tokens))) for n in names), default=0)

def search_entities(name, language, limit=8):
    params = urllib.parse.urlencode({
        "action": "wbsearchentities", "search": name, "language": language,
        "uselang": language, "type": "item", "limit": limit, "format": "json"
    })
    request = urllib.request.Request(API + "?" + params, headers={"User-Agent": UA})
    with urllib.request.urlopen(request, timeout=20) as response:
        return json.loads(response.read().decode("utf-8")).get("search", [])

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", default="qid_suggestions.csv")
    parser.add_argument("--limit", type=int, default=20)
    parser.add_argument("--delay", type=float, default=0.5)
    args = parser.parse_args()
    with Path(args.input).open(encoding="utf-8-sig", newline="") as stream:
        players = list(csv.DictReader(stream))[:args.limit]
    rows = []
    for index, player in enumerate(players, 1):
        player_id = (player.get("player_id") or player.get("id") or "").strip()
        name = (player.get("player_name") or player.get("name") or "").strip()
        club = (player.get("club") or player.get("last_club") or "").strip()
        if not player_id or not name:
            rows.append({"player_id": player_id, "player_name": name, "club": club,
                         "review_status": "INPUT_MISSING_ID_OR_NAME"})
            continue
        found = {}
        errors = []
        for language in ("pt", "en"):
            try:
                for item in search_entities(name, language):
                    qid = item.get("id", "")
                    if valid_qid(qid):
                        found[qid] = item
            except Exception as exc:
                errors.append(language + ": " + str(exc)[:160])
        if not found:
            rows.append({"player_id": player_id, "player_name": name, "club": club,
                         "review_status": "NO_WIKIDATA_SEARCH_RESULT" if not errors else "SEARCH_ERROR",
                         "search_error": " | ".join(errors)})
        for qid, item in found.items():
            label = item.get("label", "")
            description = item.get("description", "")
            aliases = extract_aliases(item.get("aliases", {}))
            score = name_match_score(name, [label], aliases)
            rows.append({
                "player_id": player_id, "player_name": name, "club": club,
                "candidate_qid": qid, "candidate_label": label,
                "candidate_description": description,
                "candidate_aliases": " ; ".join(aliases),
                "name_match_score": score,
                "candidate_url": "https://www.wikidata.org/wiki/" + qid,
                "review_status": "MANUAL_IDENTITY_REVIEW_REQUIRED",
                "warning": "Sugestão de busca textual; não associar ao catálogo sem confirmar nascimento, clubes e identificadores externos."
            })
        print(f"[{index}/{len(players)}] {name}")
        if index < len(players):
            time.sleep(max(0, args.delay))
    columns = ["player_id", "player_name", "club", "candidate_qid", "candidate_label",
               "candidate_description", "candidate_aliases", "name_match_score",
               "candidate_url", "review_status", "warning", "search_error"]
    with Path(args.output).open("w", encoding="utf-8-sig", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=columns)
        writer.writeheader()
        writer.writerows(rows)
    print(f"Registros gerados: {len(rows)}. Nenhum QID foi gravado no CSV de entrada.")

if __name__ == "__main__":
    main()
