"""Reconcile the anonymized January 2027 QA evidence without network access."""

import csv
import json
import statistics
from collections import Counter
from decimal import Decimal
from math import ceil
from pathlib import Path

REPORT = Path(__file__).resolve().parents[2] / "Docs/QA/FitMatch_AI_RealValidation"
EXTRA = REPORT / "보조자료"


def rows(path):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))


def require(condition, message):
    if not condition:
        raise ValueError(message)


def charge(row):
    # Standard GPT-6 Luna USD per million tokens on the validation date.
    total, read, write, output = (int(row[k]) for k in ("입력", "캐시읽기", "캐시쓰기", "출력"))
    plain = total - read - write
    require(row["모델"] == "gpt-6-luna" and min(plain, read, write, output) >= 0,
            "Unsupported model or inconsistent usage")
    return (plain * Decimal("0.10") + read * Decimal("0.01") +
            write * Decimal("0.125") + output * Decimal("0.50")) / 1_000_000


def main():
    calls = rows(EXTRA / "호출원장_비식별.csv")
    by_key = {r["분석대조키"]: r for r in calls}
    require(len(by_key) == len(calls) and "" not in by_key, "Non-unique or empty call key")
    for r in calls:
        require(charge(r) == Decimal(r["추정_USD"]), f"Cost mismatch in ledger row {r['순번']}")
    total = sum(charge(r) for r in calls)
    require(total <= 5, "Exceeded the authorized QA budget")

    products = rows(REPORT / "02_Product_100_Results.csv")
    checks = json.loads((EXTRA / "최종_계약검사.json").read_text(encoding="utf-8"))
    require(len(products) == len(checks) == 100 and
            len({(p["쇼핑몰"], p["상품번호"]) for p in products}) == len(products),
            "Incomplete or duplicate product set")
    for p, check in zip(products, checks):
        require((p["상품번호"], p["분석대조키"]) == (check["상품"], check["호출"]) and
                p["수치계약"] == check["status"] == "PASS" and not check["issues"] and
                p["AI일치"] == check["modelSelection"] == "PASS" and
                p["저장확인"] == check["storage"] == "CONFIRMED" and
                int(p["사이즈수"]) == check["evidence"]["sizes"],
                f"Product audit mismatch for {p['상품번호']}")
        call = by_key[p["분석대조키"]]
        require((p["입력토큰"], p["출력토큰"]) == (call["입력"], call["출력"]),
                f"Token mismatch for {p['상품번호']}")

    trials = products + rows(EXTRA / "추가검증_35건.csv") + rows(EXTRA / "개발_v23_8건.csv")
    require(len({p["분석대조키"] for p in trials}) == len(trials), "Reused evaluation call")
    for p in trials:
        call = by_key[p["분석대조키"]]
        require(call["HTTP"] == "200" and call["계약결과"] == "ready" and
                Decimal(p.get("추정_USD") or p["호출비용_USD"]) == charge(call) and
                ("모델시간_ms" not in p or p["모델시간_ms"] == call["공급자_ms"]),
                f"Call mismatch for {p['상품번호']}")
    ms = sorted(int(r["공급자_ms"]) for r in calls)
    print("products", len(products), "review", dict(Counter(p["검증결과"] for p in products)))
    print("trials", len(trials), "paid", len(calls), "ready",
          sum(r["계약결과"] == "ready" for r in calls), "estimated USD", total)
    print("provider ms mean/median/p95", round(statistics.mean(ms)), statistics.median(ms),
          ms[ceil(len(ms) * 0.95) - 1])


if __name__ == "__main__":
    main()
