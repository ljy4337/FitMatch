#!/usr/bin/env python3
"""Build the reviewed QA28 database adoption SQL without connecting to any database."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
SQL = ROOT / "supabase/sql/production28"

STAGES = (
    ("sql/bugfix1012_user_size_recovery_Apply.sql", True),
    ("migrations/20261012230000_size_decision_v3.sql", True),
    ("migrations/20261222220000_closet_deletion_sync.sql", True),
    ("migrations/20261223100000_closet_wear_feedback.sql", True),
    ("sql/qa/20261227052700_qa_linked_edit_canonical.sql", False),
    ("sql/qa/20261227081000_qa_linked_edit_owner.sql", False),
    ("migrations/20261223101000_personal_size_v1.sql", False),
    ("migrations/20261223220000_auto_retailer_groups.sql", False),
    ("migrations/20261223220200_personal_size_sensitivity.sql", False),
    ("migrations/20261223224500_single_size_purchase.sql", False),
    ("migrations/20261223225500_personal_size_known_fit.sql", False),
    ("migrations/20261226152300_wardrobe_balance.sql", False),
    ("migrations/20261226193500_personal_size_single_reference.sql", False),
    ("sql/qa/20261227100000_eight_seconds_retailer_reference.sql", False),
)


def stage_body(relative, wrapped):
    source = (ROOT / "supabase" / relative).read_text(encoding="utf-8")
    transaction_commands = list(
        re.finditer(r"^(?:begin|commit|rollback)(?:\s+work)?;[ \t]*$", source, re.I | re.M)
    )
    if wrapped:
        if [m.group().lower().strip() for m in transaction_commands] != [
            "begin;",
            "commit;",
        ]:
            raise ValueError(f"Unexpected transaction statements in {relative}")
        begin, commit = transaction_commands
        if source[commit.end():].strip() or any(
            line.strip() and not line.lstrip().startswith("--")
            for line in source[:begin.start()].splitlines()
        ):
            raise ValueError(f"Unexpected SQL outside transaction in {relative}")
        return (source[:begin.start()] + source[begin.end():commit.start()]).strip()
    if transaction_commands:
        raise ValueError(f"Unexpected transaction statements in {relative}")
    return source.rstrip()


def build(directory):
    sections = [
        "-- FitMatch QA28 production rehearsal and reviewed candidate SQL.",
        "-- See Docs/QA/QA28Production.md before applying to a hosted project.",
        "BEGIN;",
        "SET LOCAL lock_timeout = '5s';",
        "SET LOCAL search_path = public, extensions;",
        (SQL / "preflight.sql").read_text(encoding="utf-8").rstrip(),
    ]
    for relative, wrapped in STAGES:
        sections.extend((f"-- supabase/{relative}", stage_body(relative, wrapped)))
    sections.extend(((SQL / "assert_postflight.sql").read_text(encoding="utf-8").rstrip(), "COMMIT;", ""))
    script = "\n\n".join(sections).encode("utf-8")
    directory.mkdir(mode=0o700, parents=False, exist_ok=False)
    (directory / "fitmatch_qa28_adoption.sql").write_bytes(script)
    (directory / "manifest.json").write_text(json.dumps({
        "reviewed_production_ref": "aqhrupgjpmrtnystottx",
        "database_changes_executed_by_builder": False,
        "sha256": sha256(script).hexdigest(),
        "sources": [relative for relative, _ in STAGES],
    }, indent=2) + "\n")
    print(directory / "fitmatch_qa28_adoption.sql")


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new local output directory")
    build(parser.parse_args().output)
