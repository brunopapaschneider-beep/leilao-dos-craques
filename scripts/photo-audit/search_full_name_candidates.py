#!/usr/bin/env python3
"""Search Wikidata for candidates using verified full names from official club/federation sources."""
import argparse
import csv
import json
import time
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://www.wikidata.org/w/api.php"
UA = "LeilaoDosCraquesFullNameReview/1.0 (read-only identity research)"


def api(params):
    query = urllib.parse.urlencode({"action": "wbsearchentities", "format": "json", **params})
    request = urllib.request.Request(API + "?" + query, headers={"User-Agent": UA})
    with urllib.request.urlopen(request, timeout=35) as response:
        return json.loads(response.read().decode("utf-8"))


def search_full_names(input_path, output_path, delay=0.4, limit=10):
    with Path(input_path).open(encoding="utf-8-sig", newline="") as handle:
        players = list(csv.DictReader(handle))
    output = []
    for player in players:
        full_name = (player.get("reference_full_name") or "").strip()
        if not full_name:
            continue
        seen = set()
        for language in ("pt", "en"):
            data = api({
                "search": full_name,
                "language": language,
                "uselang": language,
                "type": "item",
                "limit": limit,
            })
            for item in data.get("search", []):
                qid = item.get("id", "")
                if not qid or qid in seen:
                    continue
                seen.add(qid)
                output.append({
                    **player,
                    "candidate_qid": qid,
                    "candidate_label": item.get("label", ""),
                    "candidate_description": item.get("description", ""),
                    "candidate_aliases": " | ".join(item.get("aliases", []) or []),
                    "review_priority": "P2_REVIEW_CONTEXT",
                    "candidate_url": item.get("concepturi", f"https://www.wikidata.org/wiki/{qid}"),
                    "search_language": language,
                    "search_match_text": (item.get("match") or {}).get("text", ""),
                    "review_status": "FULL_NAME_SEARCH_PENDING_BIOGRAPHY",
                    "warning": "Busca pelo nome completo em fonte externa; não confirma identidade.",
                })
            time.sleep(delay)
    columns = list(dict.fromkeys([
        *(players[0].keys() if players else []),
        "candidate_qid", "candidate_label", "candidate_description", "candidate_aliases",
        "review_priority", "candidate_url", "search_language", "search_match_text",
        "review_status", "warning",
    ]))
    with Path(output_path).open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=columns, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(output)
    print(f"Full-name searches: {len(players)}; candidate rows: {len(output)}; unique QIDs: {len(set(r['candidate_qid'] for r in output))}; no identity approved.")
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--delay", type=float, default=0.4)
    parser.add_argument("--limit", type=int, default=10)
    args = parser.parse_args()
    search_full_names(args.input, args.output, args.delay, args.limit)


if __name__ == "__main__":
    main()
