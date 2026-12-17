#!/usr/bin/env python3
"""Suggest Wikidata entities for manual review. Never edits the source CSV."""
import argparse
import csv
import json
import re
import time
import unicodedata
import urllib.error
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

def catalog_birth_date(player):
    """Preserve an explicit catalog DOB field; never infer it from the name."""
    for key in ("birth_date", "date_of_birth", "dob", "birthdate"):
        value = player.get(key)
        if isinstance(value, str) and value.strip():
            return value.strip()
    return ""

def catalog_nationality(player):
    """Preserve only an explicit catalog nationality value."""
    for key in ("catalog_nationality", "nationality"):
        value = player.get(key)
        if isinstance(value, str) and value.strip():
            return value.strip()
    return ""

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
    return max((round(100 * len(target_tokens & set(n.split())) / max(1, len(target_tokens | set(n.split())))) for n in names), default=0)

def football_relevance(description):
    """Classify only from Wikidata description; this is a triage hint, not identity proof."""
    value = norm(description)
    football_terms = (
        "association football player", "footballer", "football player",
        "soccer player", "jogador de futebol", "jogador profissional de futebol",
        "futebolista", "association football manager",
    )
    if any(term in value for term in football_terms):
        return "FOOTBALL_DESCRIPTION"
    if not value:
        return "DESCRIPTION_MISSING"
    return "DESCRIPTION_NOT_FOOTBALL"

def review_priority(score, relevance):
    """Rank candidates for human triage; never confirms identity or approves a QID."""
    if relevance == "FOOTBALL_DESCRIPTION" and score == 100:
        return "P1_FOOTBALL_AND_EXACT_NAME"
    if relevance == "FOOTBALL_DESCRIPTION" or (score == 100 and relevance == "DESCRIPTION_MISSING"):
        return "P2_REVIEW_CONTEXT"
    return "P3_WEAK_OR_NON_FOOTBALL"


def search_entities(name, language, limit=8, retries=4):
    params = urllib.parse.urlencode({
        "action": "wbsearchentities", "search": name, "language": language,
        "uselang": language, "type": "item", "limit": limit, "format": "json"
    })
    request = urllib.request.Request(API + "?" + params, headers={"User-Agent": UA})
    for attempt in range(retries + 1):
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                return json.loads(response.read().decode("utf-8")).get("search", [])
        except urllib.error.HTTPError as exc:
            if exc.code not in (429, 503) or attempt >= retries:
                raise
            retry_after = exc.headers.get("Retry-After") if exc.headers else None
            try:
                wait = float(retry_after) if retry_after else min(60, 5 * (2 ** attempt))
            except (TypeError, ValueError):
                wait = min(60, 5 * (2 ** attempt))
            print(f"HTTP {exc.code} em Wikidata; nova tentativa em {wait:.0f}s")
            time.sleep(max(1, wait))

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", default="qid_suggestions.csv")
    parser.add_argument("--limit", type=int, default=20)
    parser.add_argument("--delay", type=float, default=1.5, help="Intervalo mínimo entre consultas ao Wikidata")
    args = parser.parse_args()
    with Path(args.input).open(encoding="utf-8-sig", newline="") as stream:
        players = list(csv.DictReader(stream))[:args.limit]
    rows = []
    last_request = 0.0
    for index, player in enumerate(players, 1):
        player_id = (player.get("player_id") or player.get("id") or "").strip()
        name = (player.get("player_name") or player.get("name") or "").strip()
        club = (player.get("club") or player.get("last_club") or "").strip()
        if not player_id or not name:
            rows.append({"player_id": player_id, "player_name": name, "club": club,
                         "birth_date": catalog_birth_date(player),
                         "catalog_nationality": catalog_nationality(player),
                         "review_status": "INPUT_MISSING_ID_OR_NAME"})
            continue
        found = {}
        errors = []
        for language in ("pt", "en"):
            try:
                wait = args.delay - (time.monotonic() - last_request)
                if last_request and wait > 0:
                    time.sleep(wait)
                found_items = search_entities(name, language)
                last_request = time.monotonic()
                for item in found_items:
                    qid = item.get("id", "")
                    if valid_qid(qid):
                        found[qid] = item
            except Exception as exc:
                last_request = time.monotonic()
                errors.append(language + ": " + str(exc)[:160])
        if not found:
            rows.append({"player_id": player_id, "player_name": name, "club": club,
                         "birth_date": catalog_birth_date(player),
                         "catalog_nationality": (player.get("catalog_nationality") or player.get("nationality") or "").strip(),
                         "review_status": "NO_WIKIDATA_SEARCH_RESULT" if not errors else "SEARCH_ERROR",
                         "search_error": " | ".join(errors)})
        for qid, item in found.items():
            label = item.get("label", "")
            description = item.get("description", "")
            aliases = extract_aliases(item.get("aliases", {}))
            score = name_match_score(name, [label], aliases)
            relevance = football_relevance(description)
            rows.append({
                "player_id": player_id, "player_name": name, "club": club,
                "birth_date": catalog_birth_date(player),
                "catalog_nationality": (player.get("catalog_nationality") or player.get("nationality") or "").strip(),
                "candidate_qid": qid, "candidate_label": label,
                "candidate_description": description,
                "candidate_aliases": " ; ".join(aliases),
                "name_match_score": score,
                "football_relevance": relevance,
                "review_priority": review_priority(score, relevance),
                "candidate_url": "https://www.wikidata.org/wiki/" + qid,
                "review_status": "MANUAL_IDENTITY_REVIEW_REQUIRED",
                "warning": "Sugestão textual. A descrição de futebol é apenas triagem; confirmar nascimento, clubes e identificadores externos antes de associar.",
            })
        print(f"[{index}/{len(players)}] {name}")
    columns = ["player_id", "player_name", "club", "birth_date", "catalog_nationality", "candidate_qid", "candidate_label",
               "candidate_description", "candidate_aliases", "name_match_score",
               "football_relevance", "review_priority", "candidate_url", "review_status", "warning", "search_error"]
    with Path(args.output).open("w", encoding="utf-8-sig", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=columns)
        writer.writeheader()
        writer.writerows(rows)
    print(f"Registros gerados: {len(rows)}. Nenhum QID foi gravado no CSV de entrada.")

if __name__ == "__main__":
    main()
