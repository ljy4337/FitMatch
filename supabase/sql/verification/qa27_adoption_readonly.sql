-- Run separately on each project with a read-only connection. No customer data.
-- A passing row only proves the named contract and its role grants exist.
with required(signature, names) as (
  values
    ('public.fitmatch_vnext_closet_sync()', array[]::text[]),
    ('public.fitmatch_vnext_update_closet_wear_feedback(uuid,jsonb)', array['p_closet_item_id','p_payload']),
    ('public.fitmatch_personal_size_v2(uuid,uuid,uuid,text)', array['p_request_id','p_product_id','p_variant_id','p_requested_group']),
    ('public.fitmatch_personal_size_history_v2(integer)', array['p_offset'])
)
select r.signature,
  case when p.oid is null then 'MISSING'
       when coalesce(p.proargnames,array[]::text[]) <> r.names or p.prorettype <> 'jsonb'::regtype then 'SHAPE_MISMATCH'
       when has_function_privilege('anon',p.oid,'execute') then 'ANON_GRANTED'
       when not has_function_privilege('authenticated',p.oid,'execute') then 'AUTH_MISSING'
       else 'PRESENT' end as contract_status
from required r left join pg_catalog.pg_proc p on p.oid=to_regprocedure(r.signature)
order by r.signature;
