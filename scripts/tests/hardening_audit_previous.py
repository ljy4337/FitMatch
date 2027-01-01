#!/usr/bin/env python3
"""Reaudit frozen local evidence. Read private raw files without copying them."""
import argparse
import csv
import hashlib
import json
import re
import subprocess
import tempfile
from collections import Counter, defaultdict
from decimal import Decimal
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BASELINE = "815277c"
PREVIOUS = ROOT / "Docs/QA/FitMatch_AI_RealValidation"
ISSUE_OUT = {
    "E450536": "화장보다 가슴·어깨 및 사용자의 여유 선호를 먼저 검토",
    "7533014": "검증된 기장 유형이 다른 외투의 길이 차를 비교 사실에서 제외",
    "4652853": "기장 근접과 가슴 감소 위험 분리",
    "E482868": "하의 핵심축 감소를 실루엣 및 활동 여유와 함께 설명",
    "4664068": "허리·엉덩이 우선, 밑단은 실루엣 보조. 대안 손실과 함께 재검증",
    "5698169": "허리·엉덩이 우선, 밑단 증가를 맞음의 이유 단독으로 쓰지 않도록 검토",
}
REPEAT_SUPPORTED = {13, 35}
REVIEW_SUFFICIENT = {
    19: "가슴 증가 방향은 전 옵션에서 확인된다. 슬림 선호와의 충돌을 설명할 수 있으나 기장은 미확인이다.",
    40: "전 옵션의 가슴 증가와 명시된 슬림 선호를 함께 설명할 수 있다. 미확인 구조를 단정할 수 없다.",
    43: "잘 맞았던 옷과 가까운 가슴의 XL과 어깨·뒷기장 근거가 있다. 다음 회차 시착으로 바뀌었으나 해석 REVIEW다.",
    56: "두 잘 맞는 옷보다 전 옵션 가슴이 작고 어깨 비교도 가능하다. 전 후보 감소 방향은 근거로 쓸 수 있다.",
    60: "가슴 및 어깨가 비교되고 최대 폭까지 작아진다. 크롭 기장을 임의로 대체하지 않아도 시착 위험을 설명할 수 있다.",
    73: "허리와 엉덩이 근접 후보가 있다. 미확인 신축성과 부족한 허벅지 근거를 따로 설명할 수 있다.",
    77: "최소 후보부터 허리와 엉덩이가 모두 커지는 방향을 설명할 수 있다. 신축성은 확인되지 않았다.",
    86: "허리·엉덩이·바깥기장이 이미 비교된다. 허벅지가 확인되지 않아도 알려진 부위에 대해 시착을 검토할 수 있다.",
    97: "허리·엉덩이 핵심 근거가 남아 있다. 구조와 허벅지 미확인의 영향은 기존 검수에서도 확인되지 않았다.",
}
DRESS_DETAIL = {
    89: "가슴단면·뒷기장은 일치. 원본 어깨·등 중심 소매는 미정규화. 허리·엉덩이 원본 없음.",
    90: "가슴둘레만 일치. 옷길이 시작점 불명, 끈 및 밑단은 허리·엉덩이 대체 불가.",
    91: "가슴·허리둘레 일치. 옷길이·어깨·소매 등은 원본만, 엉덩이 원본 없음.",
    92: "가슴단면만 일치. 상품 앞목~밑단과 옷장 어깨~밑단이 달라 길이는 제외. 허리·엉덩이 원본 없음.",
    93: "가슴·허리둘레 일치. 옷길이 시작점 불명, 밑단은 엉덩이 대체 불가.",
    94: "가슴둘레만 일치. 옷길이·어깨·밑단은 원본만, 허리·엉덩이 원본 없음.",
    95: "가슴둘레만 일치. 원본 옷길이·어깨·밑단은 남고 허리·엉덩이는 없음. 혼합 유형의 3벌 중 둘레 비교는 맞음 1벌.",
}
NEW_COLUMNS = ("이번회차_수정사항", "이번회차_동일입력_재검증", "이번회차_해결상태")
VERDICTS = {
    "recommend": "구매 추천", "conditional": "조건부 추천", "tryOn": "시착 권장",
    "hold": "구매 보류", "insufficientEvidence": "정보 부족",
}
SAFE_ID = re.compile(r"(?i)\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b")
SAFE_WORD = re.compile(r"(?:Bearer\s+[A-Za-z0-9_.-]+|[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}|\beyJ[A-Za-z0-9_.-]{25,})")


def read_csv(path):
    with path.open(encoding="utf-8-sig", newline="") as source:
        return list(csv.DictReader(source))


def read(path):
    return json.loads(path.read_text())


def label_hash(identifier):
    return hashlib.sha256(identifier.encode()).hexdigest()[:12]


def csv_write(path, rows):
    assert rows
    with path.open("w", encoding="utf-8-sig", newline="") as output:
        writer = csv.DictWriter(output, fieldnames=rows[0].keys(), lineterminator="\n")
        writer.writeheader()
        for row in rows:
            clean = {}
            for key, value in row.items():
                value = str(value)
                assert not SAFE_ID.search(value) and not SAFE_WORD.search(value), "private output rejected"
                clean[key] = "'" + value if value.startswith(("=", "+", "-", "@")) else value
            writer.writerow(clean)


def paired(*lists):
    assert len(set(map(len, lists))) == 1
    return zip(*lists)


def list_values(values):
    return " / ".join(map(str, values)) or "없음"


def size_cells(sizes, key, name_key):
    return " | ".join(
        f"{size['label']}: " + ", ".join(
            f"{axis.get(name_key) or axis.get('key')} {axis.get('value') if axis.get('value') is not None else '값없음'}"
            f" {axis.get('unit') or ''}".rstrip()
            for axis in size[key]
        )
        for size in sizes
    )


def selected_output(result, raw_model):
    answer = result["decision"]
    choice = raw_model.get("judgment", raw_model)
    sizes = {item["id"]: item["label"] for item in result["sizes"]}
    return "; ".join((
        f"{answer['verdict']}/{sizes.get(answer['primarySizeID'], '없음')}",
        f"대안 {sizes.get(answer['alternativeSizeID'], '없음')}",
        f"조건 {answer['conditionCode'] or '없음'}",
        f"원본 후보 키 {choice.get('primarySizeID') or '없음'}",
        f"근거·위험 {len(answer['reasonRefs'])}/{len(answer['riskRefs'])}",
        f"대안 이점·손실 {len(answer['alternativeBenefitRefs'])}/{len(answer['alternativeCostRefs'])}",
        "부족 " + list_values(answer["missingEvidenceCodes"]),
        "불확실 " + list_values(answer["uncertaintyCodes"]),
    ))


def core_causes(ordinal, raw, projection, output, raw_count, db_original_count):
    policy = projection["policyPrimary"]
    deficits = sorted({code for size in projection["sizes"] for code in size["missing"]})
    provided = {zone["code"] for zone in output["facts"] if zone.get("comparisonSizeId") is None}
    limitation = set(output["decision"]["missingEvidenceCodes"])
    code_reasons = {"L": "당시 계약은 정보 부족의 구체적인 실측 및 위험 참조를 모두 금지"}
    if not output["garments"]:
        code_reasons["B"] = "호환 옷 없음"
    if (len(output["garments"]) <= 1 or len(output["garments"]) < len(raw["garments"])) and deficits:
        code_reasons["C"] = "검증 표본의 호환 옷장 구성 또는 측정 종류가 제한적"
    if any(size["original_measurements"] and any(
        original.get("uncomparable_reason")
        for original in size["original_measurements"]) for size in raw["sizes"]):
        code_reasons["E"] = "원본은 저장됐으나 검증된 정규화 표현이 없는 일부 행"
    if ordinal in DRESS_DETAIL:
        code_reasons["A"] = "보존된 판매처 제공 실측표에 엉덩이 항목이 없음"
        if ordinal in {90, 91, 93, 94, 95}:
            code_reasons["F"] = "품목 대분류는 일치. 드레스 확정 상세 권위 부재로 원피스 포괄 정책의 몸통길이 축이 적용됨"
    if ordinal in {1, 6, 21, 26, 42, 47, 48, 52, 57, 64, 66, 68, 70, 74, 75, 76, 79, 89, 90, 91, 92, 93, 94, 95, 98, 100}:
        code_reasons["G"] = "비교 필수축에 방식·표현 또는 실제 길이 종류가 다른 원본/옷장 치수 존재. 호환 제한이며 변환 오류는 입증 안 됨"
    if ordinal == 17:
        code_reasons["N"] = "표본 검수는 상하 세트. 당시 서버 입력 scope는 apparel이고 상대 옷은 상의 하나"
        code_reasons["F"] = "세트 전체를 뒷받침하는 구성품 메타데이터 미확정. 상의 정책으로 처리한 원인 조사 필요"
    if ordinal in REPEAT_SUPPORTED or ordinal in REVIEW_SUFFICIENT:
        code_reasons["J"] = "같은 입력 후속 시착 PASS" if ordinal in REPEAT_SUPPORTED else "기존 실측으로 더 구체적인 판단을 검토할 수 있음. 독립 재실행 필요"
        code_reasons["K"] = "같은 입력에서 프롬프트를 바꾼 결과가 확인됨. 단일 관측으로 인과 분리 불가" if ordinal in REPEAT_SUPPORTED else "프롬프트 개선 후보. 독립 원인 미입증"
    if raw_count != db_original_count:
        code_reasons["D"] = "로컬 사전 표본과 서버 스냅샷의 원본 개수가 다름. 수집 시점 차이 포함, 파서 누락 여부 미입증"
    db_axis = {axis["code"] for size in raw["sizes"] for axis in size["normalized_measurements"]}
    input_axis = {m[0] for s in projection["sizes"] for m in s["measurements"]}
    if db_axis - input_axis:
        code_reasons["I"] = "고정 스냅샷의 정규화 축이 재구성 AI 자료에서 줄어듦. " + list_values(sorted(db_axis - input_axis))
    if not code_reasons.keys() - {"L"}:
        code_reasons["N"] = "확인되지 않은 품목 속성 또는 실측 적용 맥락. " + list_values(sorted(limitation))
    strict = ordinal in REPEAT_SUPPORTED
    supported = strict or ordinal in REVIEW_SUFFICIENT
    classification = "충분한 정보가 있으나 AI가 회피한 판단" if supported else "정당한 정보 부족"
    if ordinal in DRESS_DETAIL:
        explanation = DRESS_DETAIL[ordinal]
    elif strict:
        explanation = "같은 입력의 후속 호출이 핵심 부위를 설명하는 시착으로 PASS했다. 착용 적합이나 확정 구매를 증명하지 않는다."
    else:
        explanation = REVIEW_SUFFICIENT.get(
            ordinal,
            "보존된 자료에서 핵심축 " + list_values(deficits)
            + " 또는 미확인 제품 맥락이 남는다. 원래 보류의 독립 원인은 확정하지 않는다.",
        )
    exclusion = f"핵심 미충족 {list_values(deficits)}. 실제 비교 {list_values(sorted(provided))}."
    possible = (
        "예. 기존 치수로 알려진 방향과 남은 미확인을 분리"
        if supported else "설명은 개선 가능. 부족한 치수 자체를 현재 자료에서 복원할 수 없음"
    )
    return classification, code_reasons, exclusion, explanation, possible


def verify_and_write(raw_dir, dest):
    main = read_csv(PREVIOUS / "02_Product_100_Results.csv")
    ledger_csv = read_csv(PREVIOUS / "보조자료/호출원장_비식별.csv")
    old_review = read(PREVIOUS / "보조자료/최종_계약검사.json")
    chosen = read(raw_dir / "chosen")
    ledger_source = {entry["request_id"]: entry for entry in read(raw_dir / "costs")}
    by_hash = {label_hash(key): key for key in ledger_source}
    all_out = defaultdict(list)
    for raw_out in sorted(raw_dir.glob("*.out")):
        data = read(raw_out)
        if isinstance(data, dict) and data.get("requestId") in ledger_source:
            all_out[data["requestId"]].append(raw_out.stem)
    assert len(ledger_csv) == len(ledger_source) == len(by_hash) == len(all_out) == 396
    assert all(len(options) == 1 for options in all_out.values())
    assert len({item["분석대조키"] for item in ledger_csv}) == len(ledger_csv)
    ledger_counts = Counter()
    charges = Decimal(0)
    reject = Counter()
    ready_names = []
    archive_inventory = defaultdict(Counter)
    for public in ledger_csv:
        key = by_hash[public["분석대조키"]]
        original = ledger_source[key]
        out = read(raw_dir / (all_out[key][0] + ".out"))
        result = original["outcome"]
        group = "ready" if result == "ready" else "rejected"
        stem = all_out[key][0]
        for suffix in [".in", ".out", ".model", ".check"]:
            archive_inventory[group][suffix] += (raw_dir / (stem + suffix)).is_file()
        if group == "ready":
            ready_names.append(stem)
        assert result == public["계약결과"] and original["http"] == int(public["HTTP"])
        assert original["m"] == public["모델"]
        assert all(original[field] == int(public[label]) for field, label in (
            ("i", "입력"), ("c", "캐시읽기"), ("o", "출력"), ("ms", "공급자_ms")))
        assert int(public["캐시쓰기"]) == (
            original["w"] if original["w"] is not None else original["i"] - original["c"]
        )
        calculated = (Decimal(public["캐시읽기"]) * Decimal(".01")
                      + Decimal(public["캐시쓰기"]) * Decimal(".125")
                      + (Decimal(public["입력"]) - Decimal(public["캐시읽기"]) - Decimal(public["캐시쓰기"]))
                      * Decimal(".10") + Decimal(public["출력"]) * Decimal(".50")) / 1_000_000
        assert calculated == Decimal(public["추정_USD"])
        charges += calculated
        ledger_counts["ready" if result == "ready" else "rejected"] += 1
        if result != "ready":
            assert out["decision"] is None and out["failureCode"] == "invalidResponse"
            reject[result] += 1
    assert len(ready_names) == 375
    assert archive_inventory["ready"] == dict.fromkeys((".in", ".out", ".model", ".check"), 375)
    assert archive_inventory["rejected"][".in"] == archive_inventory["rejected"][".out"] == 21
    with tempfile.TemporaryDirectory(prefix="frozen-source-", dir=Path.cwd()) as temporary:
        baseline_file = Path(temporary) / "fit-evidence.mjs"
        source = "supabase/functions/fitmatch-advice/fit-evidence.mjs"
        baseline_file.write_bytes(subprocess.check_output(["git", "show", f"{BASELINE}:{source}"], cwd=ROOT))
        process = subprocess.check_output([
            "node", str(ROOT / "scripts/tests/hardening_audit_projection.mjs"),
            str(raw_dir), str(baseline_file),
        ], cwd=ROOT)
        projections = json.loads(process)
        frozen_reviewer = Path(temporary) / "real_fit_review.mjs"
        frozen_reviewer.write_bytes(subprocess.check_output(
            ["git", "show", f"{BASELINE}:scripts/tests/real_fit_review.mjs"], cwd=ROOT
        ))
        proof = json.loads(subprocess.check_output([
            "node", str(frozen_reviewer), str(raw_dir), *ready_names
        ], cwd=ROOT))["results"]
    by_stem = dict(paired(ready_names, proof))
    for record in by_stem.values():
        assert (record["status"], record["modelSelection"], record["storage"]) == ("PASS", "PASS", "CONFIRMED")
    followed = []
    for name, label, expected in [("추가검증_35건.csv", "추가검증", 35), ("개발_v23_8건.csv", "v23", 8)]:
        old = read_csv(PREVIOUS / "보조자료" / name)
        assert len(old) == expected
        for ordinal, entry in enumerate(old, 1):
            entry["family"] = label
            entry["row"] = ordinal
            entry["stem"] = all_out[by_hash[entry["분석대조키"]]][0]
            followed.append(entry)
    follow_by_product = defaultdict(list)
    for follow in followed:
        follow_by_product[(follow["판매처"], follow["상품번호"], follow["유형"])].append(follow)
    main_rows, insufficient_rows, issue_rows, follow_rows = [], [], [], []
    for ordinal, (historical, name, projection, previous_review) in enumerate(
        paired(main, chosen, projections, old_review), 1
    ):
        assert (len(main), len(chosen), len(projections), len(old_review)) == (100,)*4
        assert projection["name"] == name and projection["match"] and projection["garmentMatch"]
        inputs = read(raw_dir / (name + ".in"))
        out = read(raw_dir / (name + ".out"))
        model = read(raw_dir / (name + ".model"))
        raw = inputs["raw"]
        item = inputs["p"]
        recorded = label_hash(out["requestId"])
        key = [historical["쇼핑몰"], historical["상품번호"], historical["QA유형"]]
        assert historical["분석대조키"] == recorded == previous_review["호출"]
        assert historical["상품번호"] == previous_review["상품"] == item["source_product_key"]
        assert historical["QA유형"] == inputs["label"]
        assert historical["AI판단"] == VERDICTS[out["decision"]["verdict"]]
        assert historical["프롬프트"] == out["promptVersion"]
        assert historical["대상"] == item["audience_code"]
        assert len(out["sizes"]) == int(historical["사이즈수"])
        assert previous_review["evidence"] == by_stem[name]["evidence"]
        comparison_facts = sum(f.get("comparisonSizeId") is None for f in out["facts"])
        model_numeric_count = sum(len(s["measurements"]) for s in projection["sizes"])
        raw_original_count = sum(len(s["original_measurements"]) for s in item["sizes"])
        db_original_count = sum(len(s["original_measurements"]) for s in raw["sizes"])
        db_normalized_count = sum(len(s["normalized_measurements"]) for s in raw["sizes"])
        assert all(by_stem[name]["evidence"][k] == previous_review["evidence"][k]
                   for k in ("sourceRows", "normalizedRows"))
        compare_numeric_count = sum(bool(m[2]) for s in projection["sizes"] for m in s["measurements"])
        known_traits = list_values(f"{kind}={value}" for kind, value in projection["characteristics"])
        note = historical["발견사항·검수의견"].split(" · ")[-1]
        followups = follow_by_product[tuple(key)]
        # A prior followup is distinct from this hardening cycle.
        lookup = [f"{f['family']} {f['row']:02} {f['판단']} {f['검수']} (동일 {f['이전과동일입력']})" for f in followups]
        row = {
            "사례": f"P{ordinal:03}", "쇼핑몰": key[0], "상품번호": key[1], "옵션": historical["옵션"],
            "브랜드": historical["브랜드"], "상품명": historical["상품명"],
            "대분류": historical["의류분류"], "DB군": raw["classification"]["category_code"],
            "상세분류": raw["classification"].get("detailed_garment_type_code", "미확정"),
            "적용유형": projection["productSubtype"],
            "성별": historical["대상"], "QA유형": key[2],
            "서버대상옷": len(raw["garments"]), "비교옷": len(out["garments"]),
            "잘맞음_비교옷": sum(g["comfort"] == "good" for g in out["garments"]),
            "사이즈": len(out["sizes"]), "보존표본_원본치수행": raw_original_count,
            "DB_보존원본행": db_original_count, "DB_정규화치수행": db_normalized_count,
            "AI_상품치수행_복원": model_numeric_count, "옷과비교_사이즈별치수행": compare_numeric_count,
            "옷과비교_치수축종류": len({f["code"] for f in out["facts"] if f.get("comparisonSizeId") is None}),
            "비교사실_관측집단행": comparison_facts,
            "원본과정규화_행차": db_original_count-db_normalized_count,
            "정규화에서AI제외_행차": db_normalized_count-model_numeric_count,
            "AI치수중_옷비교불가_행": model_numeric_count-compare_numeric_count,
            "확보_제품특성": known_traits, "확보_소재파트수": projection["materials"],
            "확보_기장구조": list_values(raw["classification"].get(k,"미확인") for k in (
                "body_length_code", "lower_length_code", "sleeve_length_code", "product_structure_code")),
            "명시선호": (raw.get("user_preference") or {}).get("value", "미확인"),
            "AI판단": historical["AI판단"], "추천": historical["추천사이즈"], "대안": historical["대안사이즈"],
            "추천근거": historical["추천근거"], "주요위험": historical["위험요소"], "기존검수": historical["검증결과"],
            "기존실패또는검수의견": note, "이전_후속판정": list_values(lookup),
            "이번회차_해결상태": "대기",
        }
        main_rows.append(row)
        if out["decision"]["verdict"] == "insufficientEvidence":
            assert not out["decision"]["reasonRefs"] and not out["decision"]["riskRefs"]
            category, reasons, exclusion, analysis, possible = core_causes(
                ordinal, raw, projection, out, raw_original_count, db_original_count
            )
            row["기존실패또는검수의견"] = list_values(sorted(reasons)) + " | " + note
            insufficient_rows.append({
                **row, "원인코드_복수": list_values(sorted(reasons)),
                "원인근거_확정과가설": " | ".join(f"{k} {v}" for k, v in sorted(reasons.items())),
                "Q1_판매처보존원본": size_cells(
                    [dict(s, label=s["size_label"]) for s in item["sizes"]], "original_measurements", "label"),
                "Q2_DB_정규화전후": size_cells(raw["sizes"], "original_measurements", "label") + " → "
                + size_cells(raw["sizes"], "normalized_measurements", "code"),
                "Q3_호환옷_전체_맞음": f"{len(raw['garments'])}벌 후보 / {len(out['garments'])}벌 호환 / {row['잘맞음_비교옷']}벌 잘 맞음",
                "Q4_실제자료축_복원": " | ".join(
                    f"{size['label']}: " + ", ".join(f"{m[0]} {m[1]}cm(참조 {m[2]})"
                    for m in projected["measurements"])
                    for size, projected in paired(raw["sizes"], projection["sizes"])),
                "Q5_정보제외단계": f"원본→정규화 행 차 {db_original_count-db_normalized_count}, "
                f"정규화→AI 행 차 {db_normalized_count-model_numeric_count}, 옷 호환 참조 없는 축 행 {model_numeric_count-compare_numeric_count}, "
                "출력 형식에서 부족 판정에 실측·위험 참조 불가",
                "Q6_제외사유_타당성": exclusion + " 정규화 미확정과 방법 다른 축을 동일 실측으로 가정하지 않음.",
                "Q6_옷장측정기준_보존": list_values(sorted({
                    f"{metric['code']}:{metric['basis']}"
                    for garment in raw["garments"] for metric in garment["normalized_measurements"]
                })),
                "Q7_기존자료로개선": possible,
                "Q8_추가사용자입력없이해결": (
                    "기존 사실로 후보 또는 부족 설명 재검토 가능. 필요하면 판매처가 확인한 방법·구조를 추가 확보"
                    if ordinal in REPEAT_SUPPORTED or ordinal in REVIEW_SUFFICIENT
                    else "확인된 차이·실측 요청 설명은 입력 없이 개선 가능. 없는 핵심 비교 치수가 필요하면 판매처 또는 옷장 자료 보강 필요"
                ),
                "Q9_부족판단타당성": analysis, "정보부족_3종분류": category,
                "분류_근거수준": "동일 입력 후속 PASS" if ordinal in REPEAT_SUPPORTED else
                "판정 적절성 재검토 가설" if ordinal in REVIEW_SUFFICIENT else "측정 자료의 공백 직접 확인",
                "부족코드": list_values(out["decision"]["missingEvidenceCodes"]),
                "불확실코드": list_values(out["decision"]["uncertaintyCodes"]),
                **{column: "대기" for column in NEW_COLUMNS},
            })
        if historical["검증결과"] in {"FAIL", "REVIEW"}:
            issue_rows.append({
                **row, "발생입력": f"{row['쇼핑몰']}/{row['상품번호']}/{row['옵션']} · 옷장 {row['QA유형']} · "
                f"{row['적용유형']} · {row['사이즈']}사이즈 · {historical['프롬프트']}",
                "원본응답_비식별": selected_output(out, model),
                "근거_위험_이점_손실": list_values(historical[k] for k in ("추천근거","위험요소","대안이점","대안비용")),
                "당시문제_원인추정": "관찰된 문제 " + note + " · 원인 단독 귀속 미확인",
                "기존_공통수정": ISSUE_OUT.get(row["상품번호"], "해당 회차의 추가 호출 및 품목별 근거 검수 참조"),
                "기존_동일입력_재검증": list_values(lookup),
                "기존_수정전후": f"{historical['AI판단']} {historical['추천사이즈']} {historical['검증결과']} → "
                + list_values(lookup),
                "기존_해결상태": (followups[-1]["검수"] if followups and followups[-1]["이전과동일입력"] == "True"
                                else "동일 입력 후속 미검증"),
                "잔여위험": "원래 입력과 다른 회귀 및 실제 착용 결과는 독립 증거 필요",
                **{column: "대기" for column in NEW_COLUMNS},
            })
    for prior in followed:
        stem = prior["stem"]
        raw = read(raw_dir / (stem + ".in"))
        result = read(raw_dir / (stem + ".out"))
        raw_model = read(raw_dir / (stem + ".model"))
        assert prior["상품번호"] == raw["p"]["source_product_key"]
        assert prior["유형"] == raw["label"] and prior["프롬프트"] == result["promptVersion"]
        assert prior["판단"] == VERDICTS[result["decision"]["verdict"]]
        assert label_hash(result["requestId"]) == prior["분석대조키"]
        matched = next((i for i, item in enumerate(main_rows, 1)
                        if (item["쇼핑몰"], item["상품번호"], item["QA유형"])
                        == (prior["판매처"], prior["상품번호"], prior["유형"])), None)
        if matched is not None and prior["이전과동일입력"] == "True":
            old = read(raw_dir / (chosen[matched-1] + ".out"))
            assert old["inputVersion"] == result["inputVersion"] or prior["상품번호"] == "E492561"
        follow_rows.append({
            "사례": f"{prior['family']}-{prior['row']:02}", "본검수사례": f"P{matched:03}" if matched else "독립",
            "구분": prior["구분"], "판매처": prior["판매처"], "상품번호": prior["상품번호"],
            "상품명": prior["상품명"], "QA유형": prior["유형"], "사이즈": prior["사이즈수"],
            "프롬프트": prior["프롬프트"], "이전과동일입력": prior["이전과동일입력"],
            "원본응답_비식별": selected_output(result, raw_model),
            "근거·위험·이점·손실": list_values(prior[k] for k in ("근거","위험","이점","손실")),
            "기존검수": prior["검수"], "기존검수의견": prior["검수의견"],
            "계약대조": "PASS", "이번회차_해결상태": "대기",
        })
    counts = Counter(row["AI판단"] for row in main_rows)
    semantic = Counter(row["기존검수"] for row in main_rows)
    assert counts == {"구매 추천": 3, "조건부 추천": 2, "시착 권장": 45, "구매 보류": 8, "정보 부족": 42}
    assert semantic == {"PASS": 65, "REVIEW": 29, "FAIL": 6} and len(issue_rows) == 35
    assert ledger_counts == {"ready": 375, "rejected": 21}
    assert len({(row["쇼핑몰"], row["상품번호"], row["옵션"]) for row in main_rows}) == 100
    supplement = dest / "보조자료"
    supplement.mkdir(parents=True, exist_ok=True)
    csv_write(supplement / "기존_실제상품_재분류_100.csv", main_rows)
    csv_write(dest / "03_InsufficientEvidence_42.csv", insufficient_rows)
    csv_write(dest / "04_Fail_Review_35.csv", issue_rows)
    csv_write(supplement / "기존_추가검증과_v23_43.csv", follow_rows)
    report = {
        "baseline": BASELINE, "counts": dict(counts), "semantic": dict(semantic),
        "ledgerArchive": archive_inventory,
        "ledger": dict(ledger_counts), "rejectedReasons": dict(reject), "estimatedUSD": str(charges),
        "ratioRejected": round(100*ledger_counts["rejected"]/len(ledger_csv), 5),
        "primaryAudit": {"inputOutputAndModelSelection": 100, "savedReadBack": 100, "projectionMatch": 100},
        "insufficient": {
            "시스템 오류로 발생한 정보 부족": 0,
            **Counter(row["정보부족_3종분류"] for row in insufficient_rows),
        },
        "insufficientReasons": dict(Counter(code for row in insufficient_rows for code in row["원인코드_복수"].split(" / "))),
        "supports": {"oldFollowup": len(follow_rows), "completedHistoricalContractRechecks": len(by_stem)},
        "projectShapes": {name: sum(int(row[name]) for row in main_rows) for name in (
            "사이즈", "DB_보존원본행", "DB_정규화치수행", "AI_상품치수행_복원", "옷과비교_사이즈별치수행", "비교사실_관측집단행")},
    }
    (supplement / "기존_감사집계.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(report, ensure_ascii=False))


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("private_corpus", type=Path)
    args.add_argument("--destination", type=Path, required=True)
    options = args.parse_args()
    verify_and_write(options.private_corpus, options.destination)
