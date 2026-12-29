#!/usr/bin/env bash
set -euo pipefail
umask 077
if [ "$#" -ne 4 ]; then
    echo 'Usage: rehearse.sh REPO PRODUCTION_SCHEMA_CAPTURE BUNDLE_DIRECTORY ADDITIONAL_PUBLIC_SEED_SQL' >&2
    exit 2
fi
repo="$(cd "$1" && pwd -P)"
work="$(cd "$(dirname "$0")" && pwd -P)"
capture="$(cd "$2" && pwd -P)"
bundle="$(cd "$3" && pwd -P)/fitmatch_1_2.sql"
seed_file="$4"
run="$(mktemp -d "/private/tmp/fitmatch12-rehearsal.XXXXXX")"
postgres_bin="${FITMATCH_REHEARSAL_POSTGRES_BIN:-/usr/local/opt/postgresql@17/bin}"
name=fitmatch_qa28_production_rehearsal
mkdir "$run/socket"
"$postgres_bin/initdb" -D "$run/pg" --username=postgres --auth=trust --no-locale --encoding=UTF8 >"$run/init.log" 2>&1
echo "$run"
"$postgres_bin/pg_ctl" -D "$run/pg" -o "-c listen_addresses= -k $run/socket" -l "$run/postgres.log" -w start
trap '"$postgres_bin/pg_ctl" -D "$run/pg" -m immediate -w stop >/dev/null' EXIT
"$postgres_bin/createdb" -h "$run/socket" -U postgres "$name"
psql=("$postgres_bin/psql" -X -v ON_ERROR_STOP=1 -h "$run/socket" -U postgres -d "$name")
run_sql() {
    local stage="$1"
    local sql_file="$2"
    "${psql[@]}" -f "$sql_file" >"$run/$stage.log" 2>&1 || {
        tail -25 "$run/$stage.log" >&2
        return 1
    }
    echo "PASS $stage"
}
run_sql bootstrap "$work/bootstrap.sql"
for version in 20260930070930 20260930082640 20260930082651 20261002150424 20261005105711; do
    run_sql "$version" "$capture/$version.sql"
done
run_sql seed "$capture/seed.sql"
run_sql garment-seeds "$capture/garment-seeds.sql"
run_sql additional-seed "$seed_file"
run_sql before-fixtures "$work/before_fixtures.sql"
run_sql legacy-before "$work/legacy_contract.sql"
run_sql migration "$bundle"
run_sql legacy-after "$work/legacy_contract.sql"
cmp "$run/legacy-before.log" "$run/legacy-after.log"
run_sql compatibility "$repo/supabase/sql/production28/rehearsal_smoke.sql"
run_sql history "$repo/supabase/sql/tests/personal_size_history_visibility.sql"
run_sql ssf-exact "$work/ssf_exact_regression.sql"
if "${psql[@]}" -f "$bundle" >"$run/reapply.log" 2>&1 || ! grep -Eq 'Review (changed production baseline|existing sizing)' "$run/reapply.log"; then
    tail -25 "$run/reapply.log" >&2
    exit 1
fi
echo 'PASS second application blocked before DDL'
run_sql postflight "$work/postflight_12.sql"
