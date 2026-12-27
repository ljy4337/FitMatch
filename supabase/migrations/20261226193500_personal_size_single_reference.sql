-- QA. v2 adds a measurements-only recommendation for one unrated garment.
-- v1 retains its original decisions and hides the new receipt type from its history.
do $migration$
declare
  decide regprocedure := 'fitmatch_vnext.personal_size_decide_v1(text,text,jsonb,jsonb)'::regprocedure;
  recommend regprocedure := 'fitmatch_vnext.personal_size_v1(uuid,uuid,uuid,text)'::regprocedure;
  history regprocedure := 'fitmatch_vnext.personal_size_history_v1(integer)'::regprocedure;
  decision_body text;
  legacy_recommend text;
  legacy_history text;
begin
  if (select md5(prosrc) from pg_proc where oid=decide) is distinct from '275817ca624ed6f29fee3ff69027fa22'
      or (select md5(prosrc) from pg_proc where oid=recommend) is distinct from 'c82bfb0531894c6d40dc118cfe1dd434'
      or (select md5(prosrc) from pg_proc where oid=history) is distinct from '84b45781a345e2cfad4c4c98009dbc20'
    then raise exception 'Review existing personal size policy and history'; end if;

  select prosrc into decision_body from pg_proc where oid=decide;
  decision_body := replace(decision_body,
    'when not positive and n<2 then ''unrated_single''',
    'when not positive and n<2 and not allow_unrated_single then ''unrated_single''');
  if position('and not allow_unrated_single then' in decision_body)=0
    then raise exception 'Unexpected scoring definition'; end if;
  execute format($sql$
    create function fitmatch_vnext.personal_size_decide_v2(
      g text,target_type text,sizes jsonb,garments jsonb,allow_unrated_single boolean
    ) returns jsonb language sql immutable set search_path='' as %L
  $sql$, decision_body);

  -- Use the same decision body through both versions, without changing v1's OID or privileges.
  execute $sql$
    create or replace function fitmatch_vnext.personal_size_decide_v1(
      g text,target_type text,sizes jsonb,garments jsonb
    ) returns jsonb language sql immutable set search_path='' as $fn$
      select fitmatch_vnext.personal_size_decide_v2(g,target_type,sizes,garments,false)
    $fn$
  $sql$;

  -- Present the legacy decision if an old app retries a request saved via v2.
  -- Recalculate from the frozen inputs, without reopening the account's current closet.
  legacy_recommend := replace(pg_get_functiondef(recommend), '    return previous;', $fn$
    if previous->>'single_reference'='single-measurements-v1' then
      return (previous-'single_reference') || fitmatch_vnext.personal_size_decide_v1(
        previous->>'group_code',previous#>>'{classification,garment_type_code}',
        previous->'sizes',previous->'garments');
    end if;
    return previous;$fn$);
  legacy_history := replace(pg_get_functiondef(history),
    'where owner_id=auth.uid() order by',
    'where owner_id=auth.uid() and not (snapshot ? ''single_reference'') order by');
  if position('previous-''single_reference''' in legacy_recommend)=0
      or position('not (snapshot ? ''single_reference'')' in legacy_history)=0
    then raise exception 'Unexpected legacy snapshot definition'; end if;
  execute legacy_recommend;
  execute legacy_history;
end
$migration$;

create function fitmatch_vnext.personal_size_v2(
  p_request_id uuid,p_product_id uuid,p_variant_id uuid,p_requested_group text default null
)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  caller uuid := auth.uid();
  previous jsonb;
  original jsonb;
  scored jsonb;
  winner jsonb;
begin
  if caller is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_request_id is null or p_product_id is null or p_variant_id is null then
    raise exception 'Missing request identity';
  end if;
  -- Share the v1 request lock, history and unique key during mixed-version use.
  perform pg_advisory_xact_lock(hashtextextended(caller::text||p_request_id::text,0));
  select snapshot into previous from fitmatch_vnext.personal_size_history
    where owner_id=caller and request_id=p_request_id;
  if found then
    if (previous->>'product_id')::uuid is distinct from p_product_id
        or (previous->>'variant_id')::uuid is distinct from p_variant_id
        or previous->>'requested_group' is distinct from p_requested_group then
      raise exception 'Request identity mismatch';
    end if;
    return previous;
  end if;

  -- v1 validates exactly this owner, requested product/variant/group and the approved
  -- measurement facts. v2 accepts no client-supplied garment, measurement or classification.
  original := fitmatch_vnext.personal_size_v1(p_request_id,p_product_id,p_variant_id,p_requested_group);
  if original->>'status' is distinct from 'unrated_single'
      or jsonb_array_length(original->'used_ids') is distinct from 1
      or jsonb_array_length(original->'sizes')<2 then
    return original;
  end if;

  scored := fitmatch_vnext.personal_size_decide_v2(
    original->>'group_code',original#>>'{classification,garment_type_code}',
    original->'sizes',original->'garments',true);
  if jsonb_array_length(scored->'results') is distinct from jsonb_array_length(original->'sizes') then
    return original;
  end if;

  if scored->>'status' in ('tie','large_difference') then
    return original || scored;
  end if;

  if scored->>'status' is distinct from 'reference' then return original; end if;
  select item into winner from jsonb_array_elements(scored->'results') item
    where item->>'size_id'=scored->>'selected_size_id' and item->>'ranking'='1';
  if winner is null or not fitmatch_vnext.personal_size_core_v1(original->>'group_code',
      array(select item->>'code' from jsonb_array_elements(winner->'metrics') item)) then
    return original;
  end if;

  if exists (select 1 from jsonb_array_elements(winner->'metrics') item
      where item->>'code' in ('chest_width','chest_circumference','waist_width','waist_circumference',
                              'hip_width','hip_circumference') and item->'warning'='true'::jsonb) then
    return original || scored || jsonb_build_object('status','large_difference','selected_size_id',null);
  end if;
  if jsonb_array_length(scored->'matches') is distinct from 1
      or scored#>>'{matches,0,id}' is distinct from original#>>'{used_ids,0}'
      or scored#>>'{matches,0,size_id}' is distinct from scored->>'selected_size_id' then
    return original;
  end if;

  scored := original || scored || jsonb_build_object('single_reference','single-measurements-v1');
  insert into fitmatch_vnext.personal_size_history(owner_id,request_id,snapshot)
    values(caller,p_request_id,scored);
  return scored;
end
$$;

create function public.fitmatch_personal_size_v2(
  p_request_id uuid,p_product_id uuid,p_variant_id uuid,p_requested_group text default null
)
returns jsonb language sql security invoker set search_path='' as $$
  select fitmatch_vnext.personal_size_v2(p_request_id,p_product_id,p_variant_id,p_requested_group)
$$;

create function fitmatch_vnext.personal_size_history_v2(p_offset integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_offset is null or p_offset<0 then raise exception 'Invalid offset'; end if;
  return (select coalesce(jsonb_agg(h.snapshot order by h.created_at desc,h.request_id),'[]')
    from (select snapshot,created_at,request_id from fitmatch_vnext.personal_size_history
      where owner_id=auth.uid() order by created_at desc,request_id limit 10 offset p_offset) h);
end
$$;

create function public.fitmatch_personal_size_history_v2(p_offset integer default 0)
returns jsonb language sql stable security invoker set search_path='' as $$
  select fitmatch_vnext.personal_size_history_v2(p_offset)
$$;

revoke all on function fitmatch_vnext.personal_size_decide_v2(text,text,jsonb,jsonb,boolean),
  fitmatch_vnext.personal_size_v2(uuid,uuid,uuid,text), public.fitmatch_personal_size_v2(uuid,uuid,uuid,text),
  fitmatch_vnext.personal_size_history_v2(integer), public.fitmatch_personal_size_history_v2(integer)
  from public, anon, authenticated, service_role;
grant execute on function fitmatch_vnext.personal_size_v2(uuid,uuid,uuid,text),
  public.fitmatch_personal_size_v2(uuid,uuid,uuid,text),
  fitmatch_vnext.personal_size_history_v2(integer), public.fitmatch_personal_size_history_v2(integer)
  to authenticated;
notify pgrst, 'reload schema';
