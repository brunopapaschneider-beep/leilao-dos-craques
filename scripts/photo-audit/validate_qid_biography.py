#!/usr/bin/env python3
"""Collect structured Wikidata biography context for P1 candidates; never approves identity."""
import argparse, csv, json, re, time, unicodedata, urllib.parse, urllib.request, urllib.error
from pathlib import Path

API = "https://www.wikidata.org/w/api.php"
UA = "LeilaoDosCraquesIdentityReview/1.0 (read-only research)"
VERSION = "1.0.4"  # Separate comparison against externally verified reference birth dates
PROPS = {"P569":"birth_date","P19":"birthplace","P27":"nationality","P106":"occupation","P54":"teams","P1532":"representative_for"}

def chunks(values, size=50):
    for i in range(0, len(values), size):
        yield values[i:i+size]

def api(params, retries=4):
    query = urllib.parse.urlencode({"format":"json", **params})
    req = urllib.request.Request(API+"?"+query, headers={"User-Agent":UA})
    for attempt in range(retries+1):
        try:
            with urllib.request.urlopen(req, timeout=35) as response:
                return json.loads(response.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            if exc.code not in (429, 500, 503) or attempt >= retries:
                raise
            retry = exc.headers.get("Retry-After")
            try: wait = float(retry) if retry else min(60, 5*(2**attempt))
            except (TypeError, ValueError): wait = min(60, 5*(2**attempt))
            time.sleep(max(1, wait))

def qid_value(claim):
    try:
        value=claim["mainsnak"]["datavalue"]["value"]
        return value.get("id","") if isinstance(value,dict) else ""
    except (KeyError, TypeError):
        return ""

def time_value(claim):
    try:
        raw=claim["mainsnak"]["datavalue"]["value"]["time"]
        return raw.lstrip("+").split("T",1)[0]
    except (KeyError, TypeError, IndexError):
        return ""

def birth_date_quality(values):
    """Classify multiple Wikidata P569 values without silently choosing one."""
    values=list(dict.fromkeys(v for v in values if v))
    if not values:
        return "MISSING"
    full=[v for v in values if len(v)>=10 and v[5:7]!="00" and v[8:10]!="00"]
    partial=[v for v in values if v not in full]
    if len(set(full))>1:
        return "CONFLICTING_FULL_DATES"
    if full:
        chosen=full[0]
        for value in partial:
            if value[:4]!=chosen[:4] or (value[5:7]!="00" and value[5:7]!=chosen[5:7]):
                return "CONFLICTING_PARTIAL_AND_FULL_DATES"
        return "SINGLE_FULL_DATE" if not partial else "PARTIAL_AND_FULL_COMPATIBLE"
    known={(v[:4],v[5:7] if v[5:7]!="00" else "") for v in partial}
    years={x[0] for x in known}
    months={x[1] for x in known if x[1]}
    if len(years)>1 or len(months)>1:
        return "CONFLICTING_PARTIAL_DATES"
    return "PARTIAL_DATE_ONLY"

def normalize_catalog_birth_date(value):
    """Normalize explicit catalog date values; never infer a missing day/month."""
    value=(value or "").strip()
    if not value:
        return ""
    if re.fullmatch(r"\d{4}-\d{2}-\d{2}", value):
        return value
    match=re.fullmatch(r"(\d{2})/(\d{2})/(\d{4})", value)
    if match:
        day, month, year=match.groups()
        return f"{year}-{month}-{day}"
    match=re.fullmatch(r"(\d{2})-(\d{2})-(\d{4})", value)
    if match:
        day, month, year=match.groups()
        return f"{year}-{month}-{day}"
    if re.fullmatch(r"\d{4}-\d{2}", value):
        return value+"-00"
    if re.fullmatch(r"\d{4}", value):
        return value+"-00-00"
    return "UNPARSEABLE:"+value

def compare_reference_birth_date(reference_value, wikidata_values, wikidata_status):
    """Compare a sourced reference date separately from any catalog date field."""
    reference=(reference_value or "").strip()
    if not reference:
        return "REFERENCE_DATE_MISSING"
    status=compare_birth_dates(reference, wikidata_values, wikidata_status)
    return "REFERENCE_"+status
def normalize_identity_text(value):
    """Normalize labels for conservative exact-text comparison only."""
    value=unicodedata.normalize("NFKD", value or "")
    value="".join(c for c in value if not unicodedata.combining(c))
    return re.sub(r"[^a-z0-9]+", " ", value.casefold()).strip()

EXPLICIT_COUNTRY_NAME_ALIASES = {
    # Manually curated equivalence between the catalog's short country name
    # and the official Wikidata P27 entity label. This is not identity approval.
    "dinamarca": {"reino da dinamarca", "kingdom of denmark", "denmark"},
}

def compare_nationality(catalog_value, wikidata_labels):
    """Compare exact labels, then a narrow, explicit country-name crosswalk."""
    catalog=normalize_identity_text(catalog_value)
    labels={normalize_identity_text(x) for x in wikidata_labels if normalize_identity_text(x)}
    if not catalog:
        return "CATALOG_NATIONALITY_MISSING"
    if not labels:
        return "WIKIDATA_NATIONALITY_MISSING"
    if catalog in labels:
        return "EXACT_TEXT_MATCH"
    aliases=EXPLICIT_COUNTRY_NAME_ALIASES.get(catalog,set())
    if aliases.intersection(labels):
        return "EXPLICIT_COUNTRY_ALIAS_MATCH"
    return "NO_EXACT_TEXT_MATCH"

def compare_birth_dates(catalog_value, wikidata_values, wikidata_status):
    """Compare only explicit values and return conservative review states."""
    catalog=normalize_catalog_birth_date(catalog_value)
    if not catalog:
        return "CATALOG_DATE_MISSING"
    if catalog.startswith("UNPARSEABLE:"):
        return "CATALOG_DATE_UNPARSEABLE"
    if wikidata_status.startswith("CONFLICTING"):
        return "WIKIDATA_DATE_CONFLICT"
    if wikidata_status=="MISSING" or not wikidata_values:
        return "WIKIDATA_DATE_MISSING"
    values=[normalize_catalog_birth_date(v) for v in wikidata_values if v]
    if any(v.startswith("UNPARSEABLE:") for v in values):
        return "WIKIDATA_DATE_UNPARSEABLE"
    for value in values:
        if value[:4]!=catalog[:4]:
            continue
        if len(value)>=7 and value[5:7]!="00" and catalog[5:7]!="00" and value[5:7]!=catalog[5:7]:
            continue
        if len(value)>=10 and value[8:10]!="00" and catalog[8:10]!="00" and value[8:10]!=catalog[8:10]:
            continue
        if value==catalog:
            return "EXACT_MATCH"
        return "PARTIAL_COMPATIBLE"
    return "MISMATCH"

def entity_labels(entity):
    labels=entity.get("labels",{})
    return [labels[k]["value"] for k in ("pt","en") if k in labels]

def entity_aliases(entity):
    """Read explicit Portuguese/English country aliases; never translate or infer."""
    values=[]
    for language in ("pt","en"):
        for alias in entity.get("aliases",{}).get(language,[]):
            value=alias.get("value","") if isinstance(alias,dict) else str(alias)
            if value and value not in values:
                values.append(value)
    return values

def monolingual_claim_values(entity, prop, languages=("pt","en")):
    """Read explicit Wikidata monolingual-text claims in selected languages."""
    values=[]
    for claim in entity.get("claims",{}).get(prop,[]):
        try:
            raw=claim["mainsnak"]["datavalue"]["value"]
            if isinstance(raw,dict):
                language=raw.get("language","")
                value=raw.get("text","")
                if language in languages and value and value not in values:
                    values.append(value)
            elif isinstance(raw,str) and raw and raw not in values:
                values.append(raw)
        except (KeyError,TypeError):
            continue
    return values

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--input",required=True); p.add_argument("--output",required=True)
    p.add_argument("--delay",type=float,default=1.0)
    p.add_argument("--priority",choices=("P1_FOOTBALL_AND_EXACT_NAME","P2_REVIEW_CONTEXT"),default="P1_FOOTBALL_AND_EXACT_NAME")
    args=p.parse_args()
    with Path(args.input).open(encoding="utf-8-sig",newline="") as f:
        rows=list(csv.DictReader(f))
    rows=[r for r in rows if r.get("review_priority")==args.priority and r.get("candidate_qid")]
    qids=list(dict.fromkeys(r["candidate_qid"].strip() for r in rows if re.fullmatch(r"Q[1-9][0-9]*",r["candidate_qid"].strip())))
    entities={}
    for batch in chunks(qids):
        data=api({"action":"wbgetentities","ids":"|".join(batch),"props":"labels|descriptions|claims","languages":"pt|en","languagefallback":1})
        entities.update(data.get("entities",{})); time.sleep(args.delay)
    ref_ids=set()
    nationality_country_ids=set()
    for entity in entities.values():
        claims=entity.get("claims",{})
        for prop in PROPS:
            for claim in claims.get(prop,[]):
                ref=qid_value(claim)
                if ref:
                    ref_ids.add(ref)
                    if prop=="P27":
                        nationality_country_ids.add(ref)
    ref_labels={}
    # Fetch labels for all referenced entities, but claims only for P27 country
    # entities because P1549 demonyms are needed only for nationality matching.
    for batch in chunks(sorted(ref_ids)):
        data=api({"action":"wbgetentities","ids":"|".join(batch),"props":"labels","languages":"pt|en","languagefallback":1})
        for qid,entity in data.get("entities",{}).items():
            ref_labels[qid]=entity_labels(entity)
        time.sleep(args.delay)
    country_entities={}
    for batch in chunks(sorted(nationality_country_ids)):
        data=api({"action":"wbgetentities","ids":"|".join(batch),"props":"labels|aliases|claims","languages":"pt|en","languagefallback":1})
        country_entities.update(data.get("entities",{}))
        time.sleep(args.delay)
    out=[]
    for row in rows:
        qid=row["candidate_qid"].strip()
        entity=entities.get(qid,{})
        claims=entity.get("claims",{})
        def refs(prop):
            ids=[]
            for c in claims.get(prop,[]):
                value=qid_value(c)
                if value and value not in ids: ids.append(value)
            return ids
        birth=[]
        preferred_birth=[]
        for c in claims.get("P569",[]):
            v=time_value(c)
            if v and v not in birth: birth.append(v)
            if v and c.get("rank")=="preferred" and v not in preferred_birth:
                preferred_birth.append(v)
        birth_status=birth_date_quality(birth)
        def names(prop):
            vals=[]
            for ref in refs(prop):
                for label in ref_labels.get(ref,[]):
                    if label not in vals: vals.append(label)
            return vals
        teams=names("P54")
        club=(row.get("club") or "").strip().casefold()
        club_match=any(club and (club in x.casefold() or x.casefold() in club) for x in teams)
        occupation=names("P106")
        description=entity.get("descriptions",{}).get("pt",{}).get("value","") or entity.get("descriptions",{}).get("en",{}).get("value","")
        football_terms=("football","futebol","soccer")
        football_context=any(t in (description+" "+" ".join(occupation)).casefold() for t in football_terms)
        row_out=dict(row)
        catalog_birth_date=next((row.get(k, "") for k in ("birth_date","date_of_birth","dob","birthdate") if row.get(k, "").strip()), "")
        birth_comparison=compare_birth_dates(catalog_birth_date,birth,birth_status)
        reference_birth_date=(row.get("reference_birth_date") or "").strip()
        reference_birth_date_comparison=compare_reference_birth_date(reference_birth_date,birth,birth_status)
        catalog_nationality=next((row.get(k, "").strip() for k in ("catalog_nationality","nationality") if row.get(k, "").strip()), "")
        wikidata_nationalities=names("P27")
        # P27 gives country entities; P1549 provides explicitly stated demonyms.
        # Include country labels and Portuguese/English demonyms, without guessing.
        nationality_country_aliases=[]
        for country_qid in refs("P27"):
            for term in entity_aliases(country_entities.get(country_qid,{})):
                if term not in nationality_country_aliases:
                    nationality_country_aliases.append(term)
        nationality_terms=list(wikidata_nationalities)
        for term in nationality_country_aliases:
            if term not in nationality_terms:
                nationality_terms.append(term)
        for country_qid in refs("P27"):
            for term in monolingual_claim_values(country_entities.get(country_qid,{}),"P1549"):
                if term not in nationality_terms:
                    nationality_terms.append(term)
        nationality_comparison=compare_nationality(catalog_nationality,nationality_terms)
        row_out.update({
            "wikidata_label_pt_en":" | ".join(entity_labels(entity)),
            "wikidata_description":description,
            "wikidata_birth_date":" | ".join(birth),
            "wikidata_birth_date_preferred":" | ".join(preferred_birth),
            "wikidata_birth_date_status":birth_status,
            "wikidata_birth_date_claim_count":str(len(birth)),
            "catalog_birth_date":catalog_birth_date,
            "birth_date_comparison_status":birth_comparison,
            "reference_birth_date":reference_birth_date,
            "reference_birth_date_source":(row.get("reference_source") or "").strip(),
            "reference_birth_date_source_url":(row.get("reference_source_url") or "").strip(),
            "reference_birth_date_comparison_status":reference_birth_date_comparison,
            "wikidata_birthplace_qids":" | ".join(refs("P19")),
            "wikidata_birthplace_labels":" | ".join(names("P19")),
            "wikidata_nationality_labels":" | ".join(wikidata_nationalities),
            "wikidata_nationality_country_aliases":" | ".join(nationality_country_aliases),
            "wikidata_nationality_terms_labels_and_demonyms":" | ".join(nationality_terms),
            "catalog_nationality":catalog_nationality,
            "nationality_comparison_status":nationality_comparison,
            "wikidata_occupation_labels":" | ".join(occupation),
            "wikidata_teams_labels":" | ".join(teams),
            "catalog_club_text_match":"YES" if club_match else ("NO" if teams else "NO_TEAM_DATA"),
            "football_context":"YES" if football_context else "NOT_ESTABLISHED",
            "identity_decision":"BIOGRAPHICAL_CONTEXT_COLLECTED_PLAYER_SIDE_MATCH_REQUIRED",
            "review_warning":"Não há confirmação automática. Comparar nascimento, clubes e fontes independentes do jogador do catálogo."
        })
        out.append(row_out)
    columns=list(dict.fromkeys([*(rows[0].keys() if rows else []),
        "wikidata_label_pt_en","wikidata_description","wikidata_birth_date","wikidata_birth_date_preferred",
        "wikidata_birth_date_status","wikidata_birth_date_claim_count","catalog_birth_date","birth_date_comparison_status","reference_birth_date","reference_birth_date_source","reference_birth_date_source_url","reference_birth_date_comparison_status","wikidata_birthplace_qids",
        "wikidata_birthplace_labels","wikidata_nationality_labels","wikidata_nationality_country_aliases","wikidata_nationality_terms_labels_and_demonyms","catalog_nationality","nationality_comparison_status","wikidata_occupation_labels",
        "wikidata_teams_labels","catalog_club_text_match","football_context","identity_decision","review_warning"]))
    with Path(args.output).open("w",encoding="utf-8-sig",newline="") as f:
        w=csv.DictWriter(f,fieldnames=columns,extrasaction="ignore"); w.writeheader(); w.writerows(out)
    print(f"{args.priority} rows enriched: {len(out)}; distinct QIDs: {len(qids)}; no identity auto-approved.")

if __name__=="__main__": main()
