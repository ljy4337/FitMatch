#!/usr/bin/env python3
"""Optional signed-in QA checks. No user product data, hidden credential reads, or automatic retries."""
import argparse
import os
import sys

import release_qa_db as db

USAGE = "/rest/v1/rpc/fitmatch_qa_ai_usage_v2"
ADVICE = "/functions/v1/fitmatch-advice"
TAGS = ["minimal", "classic", "sport", "street"]


def monthly(client, user):
    rows = client.request(user, USAGE, {})
    db.require(isinstance(rows, list), "Unexpected usage contract")
    result = {}
    for row in rows:
        if row["period"] == "month":
            result[row["action"]] = tuple(row[key] for key in ("calls", "successes", "hits", "failures"))
    return result


def check(client, include_garment=False):
    client.authenticate()
    a = monthly(client, "A")
    b = monthly(client, "B")
    cases = [
        {"action": "diagnostic_probe", "bypass_cache": True},
        {"action": "catalog_style", "bypass_cache": True, "rows": [
            {"label": "Oxford shirt", "value": 0}, {"label": "Running jacket", "value": 0}]},
        {"action": "compare", "rows": [{"label": "총장", "value": 1},
                                        {"label": "가슴단면", "value": -2},
                                        {"label": "어깨너비", "value": 0.5}]}
    ]
    if include_garment:
        cases.append({"action": "garment_context", "rows": [
            {"label": "심리스다운재킷", "value": 0}, {"label": "아우터 > 다운 > 심리스", "value": 0}]})
    for case in cases:
        name = case["action"]
        reply = client.request("A", ADVICE, case)
        meta = reply["meta"]
        db.require(reply["action"] == name and meta["outcome"] == "success"
                   and meta["provider_attempted"] is True and meta["provider_responded"] is True
                   and meta["cache"] in (("miss",) if name == "garment_context" else ("bypass", "none")) and 200 <= meta["upstream_http"] < 300
                   and meta["usage_recorded"] is True, "Missing upstream or ledger evidence")
        if name == "garment_context":
            axes = {"chest_width", "back_length", "shoulder_width"}
            focus = reply["focus"]
            lenses = {"layering": {"chest_width"}, "shoulders": {"shoulder_width"},
                      "length": {"back_length", "total_length"}, "sleeves": {"sleeve_length", "sleeve_center_back_length"}}
            db.require(reply["subtype"] == "down_jacket" and set(reply) <= {"action", "meta", "subtype", "focus", "lens"}
                       and isinstance(focus, list) and 1 <= len(focus) <= 3 and all(isinstance(f, str) for f in focus)
                       and len(set(focus)) == len(focus)
                       and ("lens" not in reply or (isinstance(reply["lens"], str)
                            and focus[0] in lenses.get(reply["lens"], set())))
                       and bool(axes.intersection(focus))
                       and set(focus) <= axes.union({"sleeve_length", "sleeve_center_back_length", "total_length"}),
                       "No validated highlight for the down jacket fixture")
        elif name == "compare":
            indices = reply["indices"]
            db.require(len(indices) == len(set(indices)) == 2 and
                       all(type(i) is int and 0 <= i < len(case["rows"]) for i in indices),
                       "Invalid comparison indices")
        elif name == "catalog_style":
            db.require(reply["styles"] == ["classic", "sport"], "Unexpected public fixture classification")
        else:
            db.require(reply["styles"] == TAGS, "Unexpected probe classification")
        # Only emit known model names and counts, never raw upstream data.
        model = "gpt-6-luna" if meta.get("provider") == "openai" and meta.get("response_model") == "gpt-6-luna" else "other_or_unknown"
        counts = [meta.get(k) for k in ("input_tokens", "output_tokens")]
        print("PASS", name, "response_model", model, "input/output",
              *(n if type(n) is int and n >= 0 else "unknown" for n in counts))
    after = monthly(client, "A")
    for case in cases:
        name = case["action"]
        calls, successes, hits, failures = a.get(name, (0, 0, 0, 0))
        db.require(after.get(name) == (calls + 1, successes + 1, hits, failures),
                   "Unexpected A counters. Check concurrent use or month boundary")
    db.require(monthly(client, "B") == b, "B counters changed. Check isolation and concurrent use")
    print("PASS QA receipts for A and unchanged monthly counters for B")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--live", action="store_true", help="Up to 3 billable requests using fixed synthetic data")
    parser.add_argument("--include-garment", action="store_true", help="Add one potentially billable public jacket check")
    args = parser.parse_args()
    if not args.live:
        print("NOT RUN. Set up dedicated QA sessions and use --live for up to 3 billable requests.")
    else:
        try:
            check(db.Client(db.validate_config(os.environ)), include_garment=args.include_garment)
        except db.Blocked:
            sys.exit("BLOCKED. Check dedicated QA sessions and network. No automatic retry.")
        except db.HTTPFailure as error:
            sys.exit("FAIL. HTTP " + str(error.status) + ". Inspect QA diagnostics before retrying.")
        except Exception:
            sys.exit("FAIL. Verification incomplete. Raw details omitted.")
