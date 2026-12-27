-- Compare function metadata on the two projects independently. No account or catalog reads.
-- body_id is an equality hint for the exact stored text only. It does not establish behavior.
with required(signature) as (
  values
    ('public.fitmatch_vnext_list_closet_items()'),
    ('public.fitmatch_vnext_get_closet_item(uuid)'),
    ('public.fitmatch_vnext_upsert_closet_item(jsonb)'),
    ('public.fitmatch_vnext_update_closet_item(uuid,jsonb)'),
    ('fitmatch_vnext.upsert_closet_item_with_group_for_swift(jsonb)'),
    ('fitmatch_vnext.update_closet_item_with_group_for_swift(uuid,jsonb)'),
    ('fitmatch_vnext.update_closet_item_snapshot_base(uuid,jsonb)'),
    ('fitmatch_vnext.list_closet_items_detail_snapshot_base(uuid)'),
    ('fitmatch_vnext.find_reference_candidates_filtered(uuid,uuid,text,uuid)'),
    ('fitmatch_vnext.product_comparison_group(uuid)'),
    ('fitmatch_vnext.validate_size_decision_v3(jsonb,jsonb)')
)
select r.signature, p.oid is not null as present, p.prosecdef as definer,
       md5(p.prosrc) as body_id,
       has_function_privilege('anon', p.oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', p.oid, 'execute') as user_exec
from required r
left join pg_catalog.pg_proc p on p.oid = pg_catalog.to_regprocedure(r.signature)
order by r.signature;
