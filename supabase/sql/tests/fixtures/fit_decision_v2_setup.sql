-- Start from a fresh, local-only database named fitmatch_qa_regression.
-- Existing QA symbols, products, variants and Closet users are synthetic.
\ir ../qa_retailer_comparison_20261223.sql

begin;
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
grant usage on schema fitmatch_vnext,auth to authenticated;
create table auth.users (id uuid primary key);
create function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('fitmatch.fixture_jwt',true),'')::jsonb,'{}'::jsonb)
$$;
insert into auth.users values
  ('00000000-0000-4000-8000-000000000901'),('00000000-0000-4000-8000-000000000902');
alter table fitmatch_vnext.closet_items add column wear_comfort text,add column wear_fit text;
update fitmatch_vnext.closet_items set updated_at=clock_timestamp(),source_code_snapshot='uniqlo',wear_comfort='good',wear_fit='regular';
update fitmatch_vnext.closet_item_measurements set value_source='RETAILER_SNAPSHOT';
update fitmatch_vnext.source_measurements set native_unit_code='cm',measurement_kind='GARMENT_ACTUAL';

\ir ../../../migrations/20270101010000_fit_evidence_v2.sql
\ir ../../../migrations/20270101043311_fit_decision_v2.sql
\ir ../../../migrations/20270101131000_fit_linked_closet_evidence.sql
