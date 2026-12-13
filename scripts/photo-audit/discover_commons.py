#!/usr/bin/env python3
"""Discover Wikimedia Commons photo candidates. No Supabase writes."""
import argparse
import csv
import json
import re
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
import urllib.error
from pathlib import Path

API = "https://commons.wikimedia.org/w/api.php"
VERSION = "1.4"
UA = "LeilaoDosCraquesPhotoAudit/1.4 (research and attribution review)"
ALLOWED_LICENSE = ("cc0", "public domain", "cc by", "cc-by", "cc by-sa", "cc-by-sa", "pdm")
BLOCKED_LICENSE = ("noncommercial", "non-commercial", "no derivatives", "nd ")
RASTER_EXTENSIONS = (".jpg", ".jpeg", ".png", ".webp", ".gif", ".tif", ".tiff")

def norm(value):
    value = unicodedata.normalize("NFKD", value or "")
    value = "".join(c for c in value if not unicodedata.combining(c))
    return re.sub(r"[^a-z0-9]+", " ", value.lower()).strip()

def valid_qid(value):
    return bool(re.fullmatch(r"Q[1-9][0-9]*", (value or "").strip().upper()))

def identity_label(discovery_method):
    if discovery_method == "COMMONS_CATEGORY_QID":
        return "COMMONS_CATEGORY_QID_MATCH_REVIEW_CONTEXT"
    if discovery_method == "COMMONS_P180":
        return "COMMONS_P180_QID_MATCH_REVIEW_CONTEXT"
    return "STRICT_TITLE_MATCH_REVIEW_IDENTITY"

def pick(row, *keys):
    values = {str(k).strip().lower(): (v or "").strip() for k, v in row.items()}
    return next((values[k] for k in keys if values.get(k)), "")

def api(params, retries=2):
    query = urllib.parse.urlencode({"format": "json", "formatversion": 2, **params})
    req = urllib.request.Request(API + "?" + query, headers={"User-Agent": UA})
    for attempt in range(retries + 1):
        try:
            with urllib.request.urlopen(req, timeout=20) as response:
                return json.loads(response.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            if exc.code not in (429, 500, 502, 503, 504) or attempt >= retries:
                raise
            retry_after = exc.headers.get("Retry-After")
            try:
                wait = float(retry_after) if retry_after else min(60, 2 ** (attempt + 1))
            except (TypeError, ValueError):
                wait = min(60, 2 ** (attempt + 1))
            print("Commons HTTP " + str(exc.code) + "; nova tentativa em " + str(wait) + "s", file=sys.stderr)
            time.sleep(wait)
    raise RuntimeError("API retry loop ended unexpectedly")

def restriction_status(value):
    """Return conservative flags for Commons reuse restrictions."""
    raw = clean_html(value) if isinstance(value, str) else json.dumps(value or [], ensure_ascii=False)
    normalized = norm(raw)
    if not normalized:
        return "NO_RESTRICTION_METADATA"
    if "personality" in normalized:
        return "PERSONALITY_RIGHTS_REVIEW_REQUIRED"
    return "OTHER_RESTRICTION_REVIEW_REQUIRED"

def license_status(short, url):
    value = norm(short + " " + url).replace(" ", "-")
    # Non-commercial (NC) and no-derivatives (ND) variants are not accepted
    # by this project's preliminary filter, including abbreviated CC labels.
    if any(x in value for x in ("noncommercial", "non-commercial", "by-nc", "by-nd", "cc-nc", "cc-nd")):
        return "LICENSE_REVIEW_BLOCKED"
    if "cc0" in value or "public-domain" in value or "pdm" in value:
        return "LICENSE_CANDIDATE_ALLOWED"
    if any(x in value for x in ("cc-by-sa", "cc-by")):
        return "LICENSE_CANDIDATE_ALLOWED"
    return "LICENSE_UNCLEAR"

def identity_score(name, club, title):
    name_tokens = set(norm(name).split())
    title_tokens = set(norm(title).split())
    club_tokens = set(norm(club).split()) - {"fc", "ec", "sc", "club", "futebol"}
    name_overlap = len(name_tokens & title_tokens) / max(1, len(name_tokens))
    club_overlap = len(club_tokens & title_tokens) / max(1, len(club_tokens)) if club_tokens else 0

    # One-word names are too ambiguous to identify from a file title alone.
    if len(name_tokens) < 2:
        return 0, "NAME_TOO_COMMON_REQUIRES_EXTERNAL_IDENTITY_CHECK", False
    # Require the complete name token set, not a single shared token.
    if name_overlap < 1.0:
        return round(name_overlap * 85 + club_overlap * 15), "NAME_INCOMPLETE_DO_NOT_ASSOCIATE", False
    # A complete name match is only a candidate for human review, never approval.
    score = round(name_overlap * 85 + club_overlap * 15)
    return score, "FULL_NAME_TITLE_MATCH_REVIEW_IDENTITY", True

def clean_html(value):
    return re.sub(r"<[^>]+>", "", value or "").strip()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", default="photo_candidates.csv")
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--delay", type=float, default=1.0)
    args = parser.parse_args()
    path = Path(args.input)
    if not path.exists():
        print("Input not found: " + str(path), file=sys.stderr)
        return 2
    with path.open(encoding="utf-8-sig", newline="") as f:
        players = list(csv.DictReader(f))
    if args.limit:
        players = players[:args.limit]
    rows, seen = [], set()
    for index, row in enumerate(players, 1):
        pid = pick(row, "player_id", "id", "catalog_id")
        name = pick(row, "player_name", "name", "full_name")
        club = pick(row, "club", "last_club", "current_club")
        qid = pick(row, "wikidata_qid", "qid").upper()
        if qid and not valid_qid(qid):
            qid = ""
        if not pid or not name:
            rows.append({"player_id": pid, "player_name": name, "club": club,
                         "review_status": "INPUT_MISSING_ID_OR_NAME"})
            continue
        structured_identity = bool(qid)
        term = ("haswbstatement:P180=" + qid) if structured_identity else ('"' + name + '"' + ((" " + club) if club else ""))
        try:
            discovery_method = "COMMONS_P180" if structured_identity else "STRICT_TITLE_MATCH"
            identity_method = "COMMONS_P180_QID_MATCH_REVIEW_CONTEXT" if structured_identity else ""
            found = api({
                "action": "query", "generator": "search", "gsrsearch": term,
                "gsrnamespace": 6, "gsrlimit": 8, "prop": "imageinfo",
                "iiprop": "url|extmetadata|mime", "iiurlwidth": 800
            })
            pages = found.get("query", {}).get("pages", [])
            # If P180 has no file links, use a Commons category only when its
            # Wikidata item is exactly the already verified player QID.
            if structured_identity and not pages:
                category = "Category:" + name.replace(" ", "_")
                category_check = api({
                    "action": "query", "titles": category, "prop": "pageprops"
                })
                category_pages = category_check.get("query", {}).get("pages", [])
                category_qid = ""
                if category_pages:
                    category_qid = (category_pages[0].get("pageprops") or {}).get("wikibase_item", "")
                if category_qid == qid:
                    found = api({
                        "action": "query", "generator": "categorymembers",
                        "gcmtitle": category, "gcmtype": "file", "gcmlimit": 50,
                        "prop": "imageinfo", "iiprop": "url|extmetadata|mime",
                        "iiurlwidth": 800
                    })
                    pages = found.get("query", {}).get("pages", [])
                    discovery_method = "COMMONS_CATEGORY_QID"
                    identity_method = "COMMONS_CATEGORY_QID_MATCH_REVIEW_CONTEXT"
            accepted_for_player = 0
            for page in pages:
                title = page.get("title", "")
                if not title.lower().endswith(RASTER_EXTENSIONS):
                    continue
                info = (page.get("imageinfo") or [{}])[0]
                if not (info.get("mime") or "").startswith("image/"):
                    continue
                if structured_identity:
                    match, identity, name_gate = 100, identity_label(discovery_method), True
                else:
                    match, identity, name_gate = identity_score(name, club, title)
                    if not name_gate:
                        continue
                meta = info.get("extmetadata") or {}
                short = (meta.get("LicenseShortName") or {}).get("value", "")
                license_url = (meta.get("LicenseUrl") or {}).get("value", "")
                artist = (meta.get("Artist") or {}).get("value", "")
                credit = (meta.get("Credit") or {}).get("value", "")
                restrictions = (meta.get("Restrictions") or {}).get("value", "")
                deletion_reason = (meta.get("DeletionReason") or {}).get("value", "")
                restriction_flag = restriction_status(restrictions)
                deletion_flag = "DELETION_REVIEW_REQUIRED" if clean_html(deletion_reason) else "NO_DELETION_NOTICE"
                image_url = info.get("url", "")
                key = (pid, image_url or title)
                if key in seen:
                    continue
                seen.add(key)
                accepted_for_player += 1
                rows.append({
                    "player_id": pid, "player_name": name, "club": club,
                    "wikidata_qid": qid, "discovery_method": discovery_method,
                    "commons_file": title,
                    "commons_page_url": "https://commons.wikimedia.org/wiki/" + urllib.parse.quote(title.replace(" ", "_"), safe=":_()'"),
                    "image_url": image_url, "thumbnail_url": info.get("thumburl", ""),
                    "author": clean_html(artist), "credit": clean_html(credit),
                    "license": clean_html(short), "license_url": license_url,
                    "commons_restrictions": clean_html(restrictions),
                    "restriction_review": restriction_flag,
                    "deletion_notice": deletion_flag,
                    "match_score": match, "identity_review": identity,
                    "license_review": license_status(short, license_url),
                    "review_status": "HUMAN_REVIEW_REQUIRED"
                })
            if accepted_for_player == 0:
                rows.append({
                    "player_id": pid, "player_name": name, "club": club,
                    "wikidata_qid": qid,
                    "discovery_method": discovery_method,
                    "identity_review": identity_method or "STRICT_TITLE_SEARCH_NO_MATCH",
                    "review_status": "NO_VERIFIED_COMMONS_MATCH" if structured_identity else "NO_STRICT_NAME_MATCH"
                })
        except Exception as exc:
            rows.append({"player_id": pid, "player_name": name, "club": club,
                         "review_status": "SEARCH_ERROR", "error": str(exc)[:300]})
            print("Erro em " + name + ": " + str(exc), file=sys.stderr)
        print("[" + str(index) + "/" + str(len(players)) + "] " + name, file=sys.stderr)
        if index < len(players):
            time.sleep(max(0, args.delay))
    columns = ["player_id", "player_name", "club", "wikidata_qid", "discovery_method", "commons_file", "commons_page_url",
      "image_url", "thumbnail_url", "author", "credit", "license", "license_url",
      "commons_restrictions", "restriction_review", "deletion_notice",
      "match_score", "identity_review", "license_review", "review_status", "error"]
    with Path(args.output).open("w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=columns, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)
    candidates = sum(1 for item in rows if item.get("review_status") == "HUMAN_REVIEW_REQUIRED")
    errors = sum(1 for item in rows if item.get("review_status") == "SEARCH_ERROR")
    no_match = sum(1 for item in rows if item.get("review_status") == "NO_STRICT_NAME_MATCH")
    print("Versão do robô: " + VERSION)
    print("Jogadores consultados: " + str(len(players)) + "; candidatos para revisão: " + str(candidates))
    print("Sem correspondência estrita: " + str(no_match) + "; erros: " + str(errors))
    print("Arquivo: " + args.output)
    print("Nenhum candidato aprovado automaticamente; nenhum banco foi alterado.")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
