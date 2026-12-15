#!/usr/bin/env python3
"""Search Wikidata for candidates using verified full names from official club/federation sources."""
import argparse
import csv
import json
import time
import urllib.parse
import urllib.request
import urllib.error
from pathlib import Path

API = "https://www.wikidata.org/w/api.php"
UA = "LeilaoDosCraquesFullNameReview/1.0 (read-only identity research)"


def api(params):
    query = urllib.parse.urlencode({"action": "wbsearchentities", "format": "json", **params})
    request = urllib.request.Request(API + "?" + query, headers={"User-Agent": UA})
    for attempt in range(6):
        try:
            with urllib.request.urlopen(request, timeout=35) as response:
                return json.loads(response.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            if exc.code not in (429, 500, 502, 503, 504) or attempt == 5:
                raise
            retry_after = exc.headers.get("Retry-After") if exc.headers else None
            try:
                wait_seconds = min(float(retry_after), 60) if retry_after else min(15 * (2 ** attempt), 60)
            except (TypeError, ValueError):
                wait_seconds = min(15 * (2 ** attempt), 90)
            print(f"Wikidata HTTP {exc.code}; retry {attempt + 1}/5 after {wait_seconds:.0f}s.")
            time.sleep(wait_seconds)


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
            search_items = data.get("search", [])
            for item in search_items:
                qid = item.get("id", "")
                if not qid or qid in seen:
                    continue
                seen.add(qid)
                aliases = item.get("aliases", []) or []
                if aliases and isinstance(aliases[0], dict):
                    aliases = [alias.get("value", "") for alias in aliases]
                output.append({
                    **player,
                    "candidate_qid": qid,
                    "candidate_label": item.get("label", ""),
                    "candidate_description": item.get("description", ""),
                    "candidate_aliases": " | ".join(str(alias) for alias in aliases if alias),
                    "review_priority": "P2_REVIEW_CONTEXT",
                    "candidate_url": item.get("concepturi", f"https://www.wikidata.org/wiki/{qid}"),
                    "search_language": language,
                    "search_match_text": (item.get("match") or {}).get("text", ""),
                    "review_status": "FULL_NAME_SEARCH_PENDING_BIOGRAPHY",
                    "warning": "Busca pelo nome completo em fonte externa; não confirma identidade.",
                })
            time.sleep(delay)
            if search_items:
                break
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
