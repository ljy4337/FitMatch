#!/usr/bin/env python3
"""Produce a deterministic FitMatch 1.2 production candidate without connecting to any database."""
import argparse
import hashlib
import json
from pathlib import Path
import runpy
import subprocess

PROD = "aqhrupgjpmrtnystottx"
QA400 = "sql/qa/20261228044500_qa400_retailer_classification.sql"
MIXED = "sql/qa/20261228080000_eight_seconds_mixed_mini.sql"
SSF3 = "sql/qa/20261228085000_ssf_personal_size.sql"
SSF4 = "sql/qa/20261228103000_ssf_denim_reference.sql"
HISTORY = "migrations/20261228190000_personal_size_history_visibility.sql"

def remove_tagged_block(source, tag):
    start = f"DO ${tag}$"
    end = f"${tag}$;"
    start_index = source.index(start)
    end_index = source.index(end, start_index) + len(end)
    return source[:start_index] + source[end_index:]

def port_stage(path, body):
    if path == QA400:
        body = remove_tagged_block(body, "qa_only")
        return body[body.index("DO $qa400_function$"):]
    if path == MIXED:
        body = body[body.index("DO $ssf$"):]
        body = body.replace("  resolved jsonb;\n  product_id_ uuid;\n", "")
        a, b = body.index("  IF current_setting"), body.index("  IF EXISTS (SELECT FROM fitmatch_catalog")
        body = body[:a] + """  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='fitmatch_vnext.product_comparison_group(uuid)'::regprocedure)
        IS DISTINCT FROM '66ccc6238f82a74f008e43e696398c92'
  THEN RAISE EXCEPTION 'Expected the reviewed exact-category group resolver'; END IF;

""" + body[b:]
        a, b = body.index("    SELECT p.id INTO STRICT"), body.index("    proof := jsonb_build_object")
        body = body[:a] + body[b:]
        a, b = body.index("    resolved := fitmatch_vnext"), body.index("  END LOOP;", body.index("    resolved := fitmatch_vnext"))
        return body[:a] + body[b:]
    if path == SSF3:
        a,b = body.index("  IF current_setting"),body.index("    OR (SELECT md5(prosrc)")
        body = body[:a] + """  IF NOT EXISTS (SELECT FROM fitmatch_vnext.sources WHERE source_code='eight_seconds' AND is_active)
""" + body[b:]
        return body[body.index("DO $guard$"):].replace("Expected reviewed FitMatch QA v2 dependencies","Expected reviewed FitMatch v2 dependencies")
    if path == SSF4:
        a,b = body.index("     OR NOT EXISTS"),body.index(" THEN\n    RAISE EXCEPTION")
        body = body[:a] + """     OR NOT EXISTS (SELECT FROM fitmatch_vnext.sources WHERE source_code='eight_seconds' AND is_active)""" + body[b:]
        return body[body.index("DO $guard$"):].replace("Expected the FitMatch QA SSF setup","Expected the FitMatch SSF setup")
    return body

def build(repo, output):
    reference = runpy.run_path(str(repo / "scripts/production28/build_bundle.py"))
    stages = reference["STAGES"] + tuple(
        (stage, False) for stage in (QA400, MIXED, SSF3, SSF4, HISTORY)
    )
    pre = repo / "supabase/sql/production28/preflight.sql"
    post = repo / "supabase/sql/production28/assert_postflight.sql"
    additional_post = Path(__file__).with_name("postflight_12.sql")
    source_files = [pre, post] + [repo / "supabase" / x for x, _ in stages] + [additional_post]
    headings = [
        "-- FitMatch 1.2 production compatibility candidate. Review manifest and repro logs.",
        "-- Run only against the approved PROD project after full QA and read-only preflight.",
        "BEGIN;",
        "SET LOCAL lock_timeout = '5s';",
        "SET LOCAL search_path = public, extensions;",
        pre.read_text().rstrip(),
    ]
    for path, wrapped in stages:
        body = reference["stage_body"](path, wrapped)
        body = port_stage(path, body)
        headings.extend([f"-- supabase/{path}", body])
        if path == "sql/qa/20261227100000_eight_seconds_retailer_reference.sql":
            headings.append(post.read_text().rstrip())
    headings.extend([additional_post.read_text().rstrip(), "COMMIT;", ""])
    sql = "\n\n".join(headings).encode()
    output.mkdir(mode=0o700)
    (output / "fitmatch_1_2.sql").write_bytes(sql)
    (output / "manifest.json").write_text(json.dumps({
        "production_ref": PROD,
        "git_head": subprocess.check_output(["git", "-C", str(repo), "rev-parse", "HEAD"], text=True).strip(),
        "sql_sha256": hashlib.sha256(sql).hexdigest(),
        "sources": {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in source_files},
        "database_mutations_from_builder": False,
    }, indent=2) + "\n")

if __name__=="__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("repo", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    build(args.repo.resolve(), args.output.resolve())
