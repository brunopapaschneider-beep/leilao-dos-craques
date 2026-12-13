#!/usr/bin/env python3
"""Discover Wikimedia Commons photo candidates. No Supabase writes."""
import argparse, csv, json, re, sys, time, unicodedata, urllib.parse, urllib.request
from pathlib import Path

API = "https://commons.wikimedia.org/w/api.php"
UA = "LeilaoDosCraquesPhotoAudit/1.0 (research and attribution review)"
ALLOWED = ("cc0", "public domain", "cc by", "cc-by", "cc by-sa", "cc-by-sa", "pdm")
BLOCKED = ("noncommercial", "non-commercial", "no derivatives", "nd ")

def norm(value):
    value = unicodedata.normalize("NFKD", value or "")
    value = "".join(c for c in value if not unicodedata.combining(c))
    return re.sub(r"[^a-z0-9]+", " ", value.lower()).strip()

def pick(row, *keys):
    values = {str(k).strip().lower(): (v or "").strip() for k, v in row.items()}
    return next((values[k] for k in keys if values.get(k)), "")

def api(params):
    query = urllib.parse.urlencode({"format":"json", "formatversion":2, **params})
    req = urllib.request.Request(API + "?" + query, headers={"User-Agent":UA})
    with urllib.request.urlopen(req, timeout=30) as response:
        return json.loads(response.read().decode("utf-8"))

def license_status(short, url):
    value = (short + " " + url).lower()
    if any(x in value for x in BLOCKED): return "LICENSE_REVIEW_BLOCKED"
    if any(x in value for x in ALLOWED): return "LICENSE_CANDIDATE_ALLOWED"
    return "LICENSE_UNCLEAR"

def score(name, club, title):
    p, t = set(norm(name).split()), set(norm(title).split())
    overlap = len(p & t) / max(1, len(p))
    c = set(norm(club).split()) - {"fc","ec","sc","club","futebol"}
    club_match = len(c & t) / max(1, len(c)) if c else 0
    value = round(overlap * 85 + club_match * 15)
    verdict = ("NAME_STRONG_REVIEW_IDENTITY" if overlap >= .75 else
               "NAME_PARTIAL_REVIEW" if overlap >= .4 else
               "NAME_WEAK_DO_NOT_AUTO_ASSOCIATE")
    return value, verdict

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", default="photo_candidates.csv")
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--delay", type=float, default=.35)
    args = parser.parse_args()
    path = Path(args.input)
    if not path.exists():
        print("Input not found: " + str(path), file=sys.stderr); return 2
    with path.open(encoding="utf-8-sig", newline="") as f:
        players = list(csv.DictReader(f))
    if args.limit: players = players[:args.limit]
    rows, seen = [], set()
    for index, row in enumerate(players, 1):
        pid = pick(row, "player_id","id","catalog_id")
        name = pick(row, "player_name","name","full_name")
        club = pick(row, "club","last_club","current_club")
        if not pid or not name:
            rows.append({"player_id":pid,"player_name":name,"club":club,
                         "review_status":"INPUT_MISSING_ID_OR_NAME"})
            continue
        term = '"' + name + '"' + ((" " + club) if club else "")
        try:
            found = api({"action":"query","list":"search","srsearch":term,
                         "srnamespace":6,"srlimit":8})
            time.sleep(max(0,args.delay))
            for result in found.get("query",{}).get("search",[]):
                title = result.get("title","")
                detail = api({"action":"query","prop":"imageinfo","iiprop":"url|extmetadata",
                              "iiurlwidth":800,"titles":title})
                time.sleep(max(0,args.delay))
                for page in detail.get("query",{}).get("pages",[]):
                    info = (page.get("imageinfo") or [{}])[0]
                    meta = info.get("extmetadata") or {}
                    short = (meta.get("LicenseShortName") or {}).get("value","")
                    license_url = (meta.get("LicenseUrl") or {}).get("value","")
                    artist = (meta.get("Artist") or {}).get("value","")
                    credit = (meta.get("Credit") or {}).get("value","")
                    image_url = info.get("url","")
                    key = (pid,image_url or title)
                    if key in seen: continue
                    seen.add(key)
                    match, identity = score(name,club,title)
                    clean = lambda x: re.sub(r"<[^>]+>","",x or "").strip()
                    rows.append({
                        "player_id":pid,"player_name":name,"club":club,
                        "commons_file":title,
                        "commons_page_url":"https://commons.wikimedia.org/wiki/" + urllib.parse.quote(title.replace(" ","_"),safe=":_()'"),
                        "image_url":image_url,"thumbnail_url":info.get("thumburl",""),
                        "author":clean(artist),"credit":clean(credit),
                        "license":clean(short),"license_url":license_url,
                        "match_score":match,"identity_review":identity,
                        "license_review":license_status(short,license_url),
                        "review_status":"HUMAN_REVIEW_REQUIRED"})
        except Exception as exc:
            rows.append({"player_id":pid,"player_name":name,"club":club,
                         "review_status":"SEARCH_ERROR","error":str(exc)[:300]})
            print("Erro em " + name + ": " + str(exc),file=sys.stderr)
            continue
        print("[" + str(index) + "/" + str(len(players)) + "] " + name,file=sys.stderr)
    columns = ["player_id","player_name","club","commons_file","commons_page_url",
      "image_url","thumbnail_url","author","credit","license","license_url",
      "match_score","identity_review","license_review","review_status","error"]
    with Path(args.output).open("w",encoding="utf-8-sig",newline="") as f:
        writer = csv.DictWriter(f,fieldnames=columns,extrasaction="ignore")
        writer.writeheader(); writer.writerows(rows)
    print("Jogadores consultados: " + str(len(players)) + "; candidatos/ocorrências: " + str(len(rows)))
    print("Arquivo: " + args.output)
    print("Nenhum candidato aprovado automaticamente; nenhum banco foi alterado.")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
