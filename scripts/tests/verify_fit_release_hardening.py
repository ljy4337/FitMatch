"""Offline consistency check for the 1.3 release evaluation, not a model or UI test."""

import csv
import gzip
import hashlib
import json
import re
from collections import Counter, defaultdict
from decimal import Decimal
from itertools import combinations
from pathlib import Path

QA = Path(__file__).resolve().parents[2] / "Docs/QA"
REPORT = QA / "FitMatch_AI_ReleaseHardening"
SUPPORT = REPORT / "보조자료"
PRIOR = QA / "FitMatch_AI_RealValidation"
RATES = {
    "gpt-6-luna": ("0.10", "0.01", "0.125", "0.50"),
    "gpt-6.1-terra": ("1", "0.05", "1.25", "5"),
    "gpt-6-sol": ("2", "0.20", "2.50", "10"),
}
LABELS = {
    "recommend": "구매 추천", "conditional": "조건부 추천", "tryOn": "시착 권장",
    "hold": "구매 보류", "insufficientEvidence": "정보 부족",
}


def check(valid, explanation):
    if not valid:
        raise ValueError(explanation)


def rows(path):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        result = list(csv.DictReader(stream))
    check(all(None not in r and None not in r.values() for r in result), f"CSV width {path.name}")
    return result


def observations(name):
    with gzip.open(SUPPORT / (name + ".json.gz"), "rt", encoding="utf-8") as stream:
        return json.load(stream)


def cost(r):
    n, c, w, o = (int(r[k]) for k in ("입력", "캐시읽기", "캐시쓰기", "출력"))
    check(min(n-c-w, c, w, o) >= 0, "Inconsistent tokens")
    return sum(Decimal(p)*q for p, q in zip(RATES[r["모델"]], (n-c-w, c, w, o))) / 1_000_000


def check_facts(subject, answer):
    """Verify selected observations against both sides of each comparison."""
    sizes = {s["size"]: s["normalized"] for s in subject["sizes"]}
    check(len(sizes) == len(subject["sizes"]), "Non-unique sizes")
    primary, other = answer["first"], answer["other"]
    count = 0

    def verify(size, ref, trade=False):
        code, group, value, delta = ref
        check(size in sizes and code in sizes[size], "Unknown measurement")
        check(abs(sizes[size][code] - value) < 1e-7, "Changed size measurement")
        if trade:
            check(group is None and primary != size, "Incorrect alternative reference")
            center = sizes[primary][code]
        else:
            center = subject["observations"][group + ":" + code][0]
        check(abs((value-center)-delta) < 1e-7, "Changed factual direction")

    for ref in answer["reason"] + answer["risk"]:
        verify(primary, ref)
        count += 1
    for size, refs in answer["hold"].items():
        check(refs, "Empty hold evidence")
        for ref in refs:
            verify(size, ref)
            count += 1
    for ref in answer["benefit"] + answer["cost"]:
        verify(other, ref, trade=True)
        count += 1
    return count


def verify_group(data, evidence, ledger, stage):
    by_number = {r["상품번호"]: r for r in data}
    check(len(data) == len(by_number) == len(evidence), "Repeated product or missing evidence")
    check({r["subject"]["code"] for r in evidence} == set(by_number), "Wrong product set")
    facts = 0
    for example in evidence:
        subject, answer = example["subject"], example["answers"]["A"]
        row = by_number[subject["code"]]
        call = ledger[row["분석대조키"]]
        check((call["단계"], call["프롬프트"], call["정책"], call["모델"]) ==
              (stage, "wardrobe-20270101.17", "garment-policy-v2.6", "gpt-6.1-terra"), "Version mixing")
        check(row["호출비용_USD"] == call["추정_USD"] and row["상품번호"] == call["상품번호"], "Ledger link")
        check(row["검증결과"] in {"PASS", "REVIEW", "FAIL"} and row["소견"].strip(), "Missing review")
        check(int(row["사이즈수"]) == len(subject["sizes"]), "Lost size")
        if answer.get("rejected"):
            check(row["검증결과"] == "FAIL" and row["AI판단"] == "실측만", "Rejected call credited")
            continue
        check(row["AI판단"] == LABELS[answer["verdict"]], "Changed decision")
        check(row["수치계약"] == row["AI일치"] == "PASS" and row["저장확인"] == "CONFIRMED",
              "Receipt not verified")
        eligible = {s["size"] for s in subject["sizes"] if s["stock"] in {"available", "unknown"}}
        check((answer["first"] or "—") == row["추천사이즈"] and
              (answer["other"] or "—") == row["대안사이즈"], "Wrong candidate")
        check(all(v is None or v in eligible for v in [answer["first"], answer["other"]]), "Unavailable size")
        if answer["verdict"] == "hold":
            check(set(answer["hold"]) == eligible, "Incomplete hold")
        if answer["verdict"] == "insufficientEvidence":
            check(answer["missing"] and answer["text"], "Missing evidence unexplained")
        facts += check_facts(subject, answer)
    return facts


def verify_repeats(repeat, ledger, base):
    raw = observations("반복_60")
    check(len(raw) == len(repeat) >= 20, "Missing independent repeats")
    issued = set()
    all_equal = Counter()
    pair_equal = Counter()
    for product, runs in repeat.items():
        index = int(runs[0]["순서"]) - 1
        check(base[index]["상품번호"] == product, "Wrong sample number")
        group = raw[str(index)]
        check(3 <= len(runs) == len(group) <= 5, "Missing repeat")
        check(len({(x["inputHash"], x["promptHash"], x["schemaHash"]) for x in group}) == 1,
              "Inputs differ in repeated analysis")
        decisions = []
        for rank, (r, item) in enumerate(zip(runs, group), 1):
            key = r["분석대조키"]
            check(key not in issued and key == item["key"] and int(r["차수"]) == rank, "Duplicate repeat")
            issued.add(key)
            paid = ledger[key]
            check(item["inputHash"][:16] == r["입력해시"] and item["verifiedReceipt"] == [True, 1],
                  "Missing proof of receipt")
            check(paid["상품번호"] == product and paid["계약결과"] == r["계약"] == "ready" and
                  paid["프롬프트"] == item["prompt"] == "wardrobe-20270101.17" and
                  paid["정책"] == item["released"] == "garment-policy-v2.6" and
                  paid["모델"] == item["model"] == "gpt-6.1-terra" and item["schema"] == "fit_decision_v2",
                  "Changed experiment conditions")
            decision = item["answer"]
            check((r["판단"], r["후보"], r["대안"]) ==
                  (LABELS[decision["verdict"]], decision["first"] or "—", decision["other"] or "—"),
                  "Changed repeated decision")
            # A reordered list of the same observations is not a changed fact.
            risk = sorted(decision["unknown"] + [json.dumps(v) for v in decision["risk"]])
            claims = [(role, v) for role in ("reason", "benefit", "cost") for v in decision[role]]
            claims.extend((("hold", size), v) for size, refs in decision["hold"].items() for v in refs)
            evidence = (sorted(map(json.dumps, claims)), decision["cond"], sorted(decision["missing"]))
            decisions.append({"verdict": decision["verdict"], "size": decision["first"],
                              "alternative": decision["other"], "risk": risk, "evidence": evidence})
        for k in decisions[0]:
            values = [decision[k] for decision in decisions]
            all_equal[k] += all(x == values[0] for x in values)
            pair_equal[k] += sum(a == b for a, b in combinations(values, 2))
    check(all_equal == {"verdict": 18, "size": 18, "alternative": 18, "risk": 10, "evidence": 12}
          and pair_equal == {"verdict": 56, "size": 56, "alternative": 56, "risk": 37, "evidence": 44},
          "Repeat summary differs from released observations")
    print("Independent repeat calls", len(issued), "matching pairs", dict(pair_equal))


def verify_blind(ledger):
    blind = observations("모델_블라인드")
    index = {f"{x['case']}{letter}": (x["subject"], response)
             for x in blind for letter, response in x["answers"].items()}
    cases = defaultdict(set)
    used = set()
    for row in rows(REPORT / "08_Model_Comparison.csv"):
        subject, response = index.pop(row["블라인드키"])
        key = row["분석대조키"]
        call = ledger[key]
        check(key not in used and call["단계"] == "모델비교_v26", "Wrong comparison population")
        used.add(key)
        check(subject["code"] == row["상품번호"] == call["상품번호"] and
              row["모델"] == call["모델"] and row["계약"] == call["계약결과"] and
              row["추정_USD"] == call["추정_USD"], "Blind ledger mismatch")
        cases[subject["code"]].add(row["모델"])
        if response.get("rejected"):
            check(row["검수"] == "FAIL" and row["판단"] == "실측만", "Rejected call received a verdict")
            continue
        check(row["판단"] == LABELS[response["verdict"]] and
              row["후보"] == (response["first"] or "—") and row["대안"] == (response["other"] or "—"),
              "Blind decision altered")
        check_facts(subject, response)
    check(not index and len(cases) == 30 and all(models == set(RATES) for models in cases.values()),
          "Incomplete blind comparison")


def verify_server_snapshot(ledger):
    state = json.loads((SUPPORT / "개발_배포및권한.json").read_text())
    check(state["project"] == "hnkplvyegonlhumlejst" and state["version"] == 31 and state["verify_jwt"],
          "Wrong deployment")
    check(len({x["file"] for x in state["files"]}) == 10, "Incomplete function source list")
    for item in state["files"]:
        check(re.fullmatch(r"[a-z0-9-]+\.(ts|mjs)", item["file"]), "Expected a source filename")
        src = QA.parents[1] / "supabase/functions/fitmatch-advice" / item["file"]
        check(hashlib.sha256(src.read_bytes()).hexdigest() == item["sha256"],
              "Local source differs from frozen build " + state["commit"])
    check(len(state["tables"]) == 9 and all(
        t["rls"] and not t["auth_direct"] and not t["anon_direct"] for t in state["tables"]
    ), "Missing table protection")
    check(len(state["rights"]) == 18 and all(
        not r["anon"] and not (r["authenticated"] and r["service"]) for r in state["rights"]
    ), "Unexpected RPC permissions")
    check(len(state["budget"]) == 1 and not any(state["budget"][0].values()), "QA not closed")
    counts, = state["matches"]
    check(counts["compared"] == counts["verdicts"] == counts["equal"] ==
          sum(r["계약결과"] == "ready" for r in ledger.values()), "Incomplete originals")
    check(counts["cache_equal"] == counts["cache_total"] == 2, "Cache mismatch")


def verify_preference_removal(base, ledger):
    control = {x["subject"]["code"]: x for x in observations("선호제거_22")}
    original = {x["subject"]["code"]: x for x in observations("최종_100")}
    rows_np = rows(SUPPORT / "선호제거_22.csv")
    selected = {r["상품번호"]: r for r in base if r["QA유형"] in {"A", "B", "C"} and r["AI판단"] == "구매 보류"}
    check(set(control) == set(selected) == {r["상품번호"] for r in rows_np} and len(rows_np) == 22,
          "Preference challenge population mismatch")
    for row in rows_np:
        code, key = row["상품번호"], row["분석대조키"]
        person = original[code]["subject"]
        subject, answer = control[code]["subject"], control[code]["answers"]["A"]
        check(person["preference"] == row["이전선호"] and person["preference"] in {"slim", "regular", "over"},
              "Missing initial preference")
        check(subject == {**person, "preference": None}, "Other changes in preference control")
        check(selected[code]["분석대조키"] == row["본표키"] and row["본표키"] != key, "Not a fresh challenge")
        call = ledger[key]
        check(call["단계"] == "선호제거" and call["상품번호"] == code and
              call["추정_USD"] == row["추정USD"] and call["프롬프트"] == "wardrobe-20270101.17" and
              call["모델"] == "gpt-6.1-terra" and row["저장일치"] == "PASS", "Wrong preference ledger")
        check(LABELS[answer["verdict"]] == row["AI판단"] and (answer["first"] or "—") == row["추천사이즈"]
              and (answer["other"] or "—") == row["대안사이즈"], "Changed preference verdict")
        check_facts(subject, answer)
    print("Separate no-preference challenge", Counter(r["AI판단"] for r in rows_np))


def verify_jacket_experiments(base, ledger):
    """Lock the supplied measurements, never an expected purchase verdict."""
    code, color = "E492561", "19"
    chart = {"S": (60, 55, 64.5), "M": (63, 56.5, 66.5), "L": (66, 58, 68.5),
             "XL": (70, 60, 71.5), "XXL": (74, 62, 72.5), "3XL": (78, 64, 73.5),
             "4XL": (82, 66, 74.5)}
    axes = ("chest_width", "shoulder_width", "back_length")
    profile = dict(zip(axes, (75, 53, 76)))
    baseline, = (r for r in base if r["상품번호"] == code and r["옵션"] == color)
    subject, = (x["subject"] for x in observations("최종_100") if x["subject"]["code"] == code)
    check({s["size"]: tuple(s["normalized"][axis] for axis in axes)
           for s in subject["sizes"]} == chart, "Jacket size table changed")
    check(all(subject["observations"]["g1:" + k][0] == v for k, v in profile.items()),
          "Wrong garment measurements")
    trials = observations("목적과_옷장")
    check(len(trials) == len({x["key"] for x in trials}) == len({x["inputHash"] for x in trials}) == 6
          and len({x["promptHash"] for x in trials}) == 1, "Missing controlled experiments")
    check(len({x["schemaHash"] for x in trials if x["qa"] == "D"}) == 1, "Changed owner schema")
    seen = set()
    for x in trials:
        entry = ledger[x["key"]]
        condition = tuple((x[k] or {}).get("value") for k in ("preference", "purpose"))
        check(x["product"] == entry["상품번호"] == code and x["option"] == color
              and x["sizes"] == len(chart) and x["verifiedReceipt"] == [True, 1]
              and x["model"] == entry["모델"] == "gpt-6.1-terra"
              and x["prompt"] == entry["프롬프트"] == "wardrobe-20270101.17"
              and x["released"] == entry["정책"] == "garment-policy-v2.6", "Invalid jacket receipt")
        if x["qa"] == "D":
            check(len(x["closet"]) == 1 and x["closet"][0]["measurements"] == profile
                  and x["closet"][0]["comfort"] == "good" and x["closet"][0]["size"] == "3XL",
                  "Garment changed in preference experiment")
            if condition == (None, None):
                check(x["key"] == baseline["분석대조키"], "Different baseline")
            else:
                check(entry["단계"] == "선호실험", "Incorrect preference cohort")
            check_facts(subject, x["answer"])
            seen.add(condition)
        else:
            check(x["qa"] == "H" and condition == (None, None) and len(x["closet"]) == 2
                  and entry["단계"] == "옷장실험", "Wardrobe-only experiment changed")
    check(seen == {(None, None), ("regular", None), ("over", None), (None, "similarFit"),
                   (None, "thickInner")}, "Missing owner condition")
    print("Verified jacket inputs", len(chart), "sizes,", len(seen), "conditions, separate wardrobe")


def main():
    old = rows(PRIOR / "02_Product_100_Results.csv")
    base, held = rows(REPORT / "11_Final_Product_100.csv"), rows(REPORT / "12_Independent_Product_30.csv")
    selected = SUPPORT / "독립표본_선정.csv"
    check(hashlib.sha256(selected.read_bytes()).hexdigest() ==
          "7edef008d0e6e2cc1f5dcd6feb4d571d14c29d9759f639b381274c570f1b21ce", "Independent set edited")
    identity = lambda r: (r["상품번호"], r["옵션"])
    check(len(old) == len(base) == 100 and list(map(identity, old)) == list(map(identity, base)), "Baseline drift")
    check(len(held) == 30 and {identity(r) for r in rows(selected) if r["구분"] == "검증"} ==
          set(map(identity, held)), "Holdout selection drift")
    check(not {r["상품번호"] for r in base}.intersection(r["상품번호"] for r in held), "Holdout leakage")
    calls = rows(SUPPORT / "신규_호출원장.csv")
    ledger = {r["분석대조키"]: r for r in calls}
    check(len(ledger) == len(calls), "Repeated bill")
    check(not set(ledger).intersection(r["분석대조키"] for r in rows(PRIOR / "보조자료/호출원장_비식별.csv")),
          "Previous calls counted again")
    check(all(cost(r) == Decimal(r["추정_USD"]) for r in calls), "Cost mismatch")
    total = sum(map(cost, calls))
    check(total <= 5, "Budget exceeded")
    count = 0
    for data, name, stage in [(base, "최종_100", "기존100"), (held, "독립_30", "신규30")]:
        count += verify_group(data, observations(name), ledger, stage)
        check(sum(r["단계"] == stage for r in calls) == len(data), "Paid sample count")
        print(stage, Counter(r["검증결과"] for r in data), Counter(r["AI판단"] for r in data))
    for name, expected in [("03_InsufficientEvidence_42.csv", 42), ("04_Fail_Review_35.csv", 35),
                           ("08_Model_Comparison.csv", 90)]:
        check(len(rows(REPORT / name)) == expected, f"Wrong count {name}")
    verify_server_snapshot(ledger)
    verify_blind(ledger)
    verify_jacket_experiments(base, ledger)
    verify_preference_removal(base, ledger)
    results = {identity(r): r for r in base}
    for filename in ("03_InsufficientEvidence_42.csv", "04_Fail_Review_35.csv"):
        source = rows(REPORT / filename)
        check(len(set(map(identity, source))) == len(source), "Duplicated historical case")
        for prior in source:
            final = results[identity(prior)]
            for current, linked in [("검증결과", "최종_검수"), ("분석대조키", "최종_대조키"),
                                    ("AI판단", "최종_판단"), ("추천사이즈", "최종_사이즈"),
                                    ("대안사이즈", "최종_대안")]:
                check(final[current] == prior[linked], "Historical follow-up differs from final")
    for call in calls:
        accepted = call["계약결과"] == "ready"
        check(call["저장"] == str(accepted) and (call["판단동일"] == "True") == accepted,
              "Receipt and observed decision do not match the disposition")
    repeat = defaultdict(list)
    for r in rows(REPORT / "10_Decision_Consistency.csv"):
        repeat[r["상품번호"]].append(r)
    verify_repeats(repeat, ledger, base)
    extras = observations("추가_회귀7")
    check(len(extras) == 7 and len({x["subject"]["code"] for x in extras}) == 7, "Extra case count")
    print("Verified factual references", count, "extra", sum(
        check_facts(x["subject"], x["answers"]["A"]) for x in extras))
    final = [r for r in calls if r["프롬프트"] == "wardrobe-20270101.17"]
    check(len(final) == 205 and all(r["계약결과"] == "ready" and r["모델"] == "gpt-6.1-terra" for r in final),
          "Frozen version count or contract changed")
    check(len(calls) == 502 and sum(r["계약결과"] != "ready" for r in calls) == 5, "Missing trials")
    for path in REPORT.rglob("*"):
        if path.suffix not in {".csv", ".gz", ".md", ".tsv", ".json"}:
            continue
        raw = (gzip.decompress(path.read_bytes()) if path.suffix == ".gz" else path.read_bytes()).decode("utf-8-sig")
        check(not re.search(r"(?i)(/Users/|[a-z0-9_.+-]+@[a-z0-9-]+\.[a-z0-9.-]+|"
                            r"[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12})", raw),
              f"Check privacy in {path.name}")
        check(not re.search(r'(?i)(bearer\s+[a-z0-9._-]{16,}|@example\.com|sk-[a-z0-9_-]{24,}|eyJ[\w-]{20,}\.)', raw),
              f"Check redaction in {path.name}")
    print("Reconciled paid calls", len(calls), "USD", total, "repeat products", len(repeat))


if __name__ == "__main__":
    main()
