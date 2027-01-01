#!/usr/bin/env bash
# All data, sessions and OpenAI responses are synthetic. Requires PostgreSQL 17
# tools and Deno with the application's supabase-js dependency pre-cached.
set -euo pipefail
cd "$(dirname "$0")"
unset PGHOST PGHOSTADDR PGUSER PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE
cluster="$(mktemp -d /tmp/fit-http-v2.XXXXXXXX)"
initdb -D "$cluster/data" -U postgres -A trust --no-locale -E UTF8 >"$cluster/init.log"
pg_ctl -D "$cluster/data" -l "$cluster/server.log" -o "-c listen_addresses='' -k $cluster" -w start
cleanup_fit_http() {
  pg_ctl -D "$cluster/data" -m fast -w stop
  rm -r -- "$cluster"
}
trap cleanup_fit_http EXIT
createdb -h "$cluster" -U postgres fitmatch_qa_regression
{ echo '\ir fixtures/fit_decision_v2_setup.sql'; echo 'commit;'; } |
  psql -X -v ON_ERROR_STOP=1 -h "$cluster" -U postgres -d fitmatch_qa_regression >"$cluster/init.sql.log"
psql -X -q -v ON_ERROR_STOP=1 -h "$cluster" -U postgres -d fitmatch_qa_regression \
  -f ../../migrations/20270101064000_fit_access_and_usage_v2.sql \
  -f ../../migrations/20270101064500_fit_explicit_preference_v2.sql \
  -f ../../migrations/20270101095000_fit_evidence_context.sql
for mode in qa production; do
  deno run --no-lock --cached-only --allow-run=psql --allow-env fit_http_v2.check.mjs "$cluster" "$mode"
done

# A new database process and a fresh session for each read. No in-memory
# record, surviving connection or current product/Closet data may be required.
fixture_query() {
  psql -X -qAt -v ON_ERROR_STOP=1 -h "$cluster" -U postgres -d fitmatch_qa_regression -c "$1"
}
history_query() {
  fixture_query "set role authenticated; set fitmatch.fixture_owner='00000000-0000-4000-8000-000000000$1';
    select public.fitmatch_fit_history_v2();"
}
evidence="set role authenticated; set fitmatch.fixture_owner='00000000-0000-4000-8000-000000000901';
 select public.fitmatch_fit_evidence_v2(gen_random_uuid(),'00000000-0000-4000-8000-000000000001',
 '00000000-0000-4000-8000-000000000019','B')->>'input_version';"
prior="$(history_query 901)"
version="$(fixture_query "$evidence")"
[[ -n "$prior" && "$prior" != '[]' && -n "$version" ]]
fixture_query "update fitmatch_vnext.closet_items set wear_comfort='small'
  where user_id='00000000-0000-4000-8000-000000000901';"
updated="$(fixture_query "$evidence")"
[[ "$version" != "$updated" && "$prior" == "$(history_query 901)" ]]
fixture_query "update fitmatch_vnext.products set product_name='바뀐 상품명'
  where id='00000000-0000-4000-8000-000000000001';"
[[ "$updated" != "$(fixture_query "$evidence")" ]]
pg_ctl -D "$cluster/data" -l "$cluster/server.log" -m fast -w restart
[[ "$(history_query 902)" == '[]' && "$(history_query 901)" == "$prior" ]]
echo "PASS cold restart, changed Closet and product, new database sessions, identical owner history"

# Optional bridge to the iOS contract test. Use a new, private file and the
# actual RPC bytes from the restarted synthetic database, never the model stub.
if [[ -n "${FITMATCH_FIT_HTTP_REPLAY:-}" ]]; then
  [[ "$FITMATCH_FIT_HTTP_REPLAY" = /* && ! -e "$FITMATCH_FIT_HTTP_REPLAY" ]]
  (umask 077; set -C; history_query 901 > "$FITMATCH_FIT_HTTP_REPLAY")
fi
