-- QA only. Build 19 decodes a closed action enum, so version the read RPC.
do $$ begin
  if to_regclass('public.fitmatch_ai_primary_requests') is null or
     to_regclass('fitmatch_vnext.ai_advice_daily') is null then
    raise exception 'Missing QA prerequisites';
  end if;
end $$;
alter table fitmatch_vnext.ai_advice_daily drop constraint ai_advice_daily_action_check,
  add constraint ai_advice_daily_action_check check (
    action in ('compare','recommend','catalog_style','diagnostic_probe','garment_context'));
alter function public.fitmatch_qa_ai_usage() rename to fitmatch_qa_ai_usage_v2;
create function public.fitmatch_qa_ai_usage() returns jsonb language sql stable security invoker set search_path='' as $$
  select coalesce(jsonb_agg(item),'[]'::jsonb)
  from jsonb_array_elements(public.fitmatch_qa_ai_usage_v2()) item
  where item->>'action'<>'garment_context'
$$;
revoke all on function public.fitmatch_qa_ai_usage() from public,anon,service_role;
grant execute on function public.fitmatch_qa_ai_usage() to authenticated;
