-- Additive. Keep the existing whole-wardrobe preference and every stored result.
-- Only an authenticated owner can set an explicit intent for a confirmed type.
create table fitmatch_vnext.fit_intent_v2 (
  owner_id uuid not null references auth.users(id) on delete cascade,
  garment_type text not null,
  fit text check (fit in ('slim','regular','semi_over','over')),
  purpose text check (purpose in ('similarFit','thickInner')),
  primary key(owner_id,garment_type)
);
create table fitmatch_vnext.fit_area_feedback_v2 (
  owner_id uuid not null references auth.users(id) on delete cascade,
  item_id uuid not null,
  item_revision timestamptz not null,
  area text not null check (area in ('chest','waist','hip','shoulder','thigh','length','armhole','sleeve','torso')),
  comfort text check (comfort in ('small','good','large')),
  primary key(owner_id,item_id,area)
);
alter table fitmatch_vnext.fit_intent_v2 enable row level security;
alter table fitmatch_vnext.fit_area_feedback_v2 enable row level security;
revoke all on fitmatch_vnext.fit_intent_v2,fitmatch_vnext.fit_area_feedback_v2 from public,anon,authenticated,service_role;

create function public.fitmatch_fit_intent_v2(p_garment_type text,p_fit text,p_purpose text)
returns boolean language plpgsql security definer set search_path='' as $$
declare u uuid:=fitmatch_vnext.fit_caller_v2();
begin
  perform 1 from fitmatch_vnext.garment_types where is_active and garment_type_code=p_garment_type
    and category_code not in ('shoes','accessories')
    and (p_purpose is distinct from 'thickInner' or category_code='outerwear');
  if not found then raise exception 'Unknown garment intent' using errcode='22023'; end if;
  insert into fitmatch_vnext.fit_intent_v2(owner_id,garment_type,fit,purpose)
    values(u,p_garment_type,p_fit,p_purpose)
    on conflict(owner_id,garment_type) do update set fit=excluded.fit,purpose=excluded.purpose;
  return true;
end $$;

-- Bound to the item revision. Editing or deleting the item invalidates the observation.
create function public.fitmatch_fit_area_v2(p_item uuid,p_revision timestamptz,p_area text,p_comfort text)
returns boolean language plpgsql security definer set search_path='' as $$
declare u uuid:=fitmatch_vnext.fit_caller_v2();
begin
  perform 1 from fitmatch_vnext.closet_items where id=p_item and user_id=u and deleted_at is null
    and updated_at=p_revision for share;
  if not found then return false; end if;
  insert into fitmatch_vnext.fit_area_feedback_v2(owner_id,item_id,item_revision,area,comfort)
    values(u,p_item,p_revision,p_area,p_comfort)
    on conflict(owner_id,item_id,area) do update set comfort=excluded.comfort,item_revision=excluded.item_revision;
  return true;
end $$;

-- Map exact official fields only. A missing, conflicting, variant-dependent or unrecognised
-- line contributes nothing. Never forward HTML, descriptions or ingestion metadata.
create function fitmatch_vnext.fit_design_attributes_v2(p_source text,p_key text,p_api jsonb)
returns jsonb language sql immutable set search_path='' as $$
  with verified as (
    select p_api#>>'{details,result,designDetail}' as detail, p_api#>>'{details,result,composition}' as composition
    where p_source='uniqlo' and p_api->>'source_code'=p_source and p_api->>'source_product_key'=p_key
      and p_api->>'contract_version'='fitmatch-retailer-api-v1'
      and (p_api#>>'{details,result,productId}'=p_key or
        (p_key ~ '^E[0-9]+$' and p_api#>>'{details,result,productId}'=p_key||'-000'))
  ), fields as (
    select trim(split_part(l,':',1)) k, trim(substr(l,strpos(l,':')+1)) v from verified
      cross join lateral regexp_split_to_table(detail,'<br[ ]*/?>') l where strpos(l,':')>0
  ), facts as (
    select k,min(v) v from fields group by k having count(*)=1
  ), vocab(k,v,attribute,val) as (values
    ('- 핏','약간 여유있는 핏(릴랙스)','fit','relaxed'),('- 핏','보통 핏(레귤러)','fit','regular'),
    ('- 핏','여유있는 핏(오버사이즈)','fit','oversize'),('- 핏','여유있는 핏(루즈)','fit','relaxed'),
    ('- 핏','슬림 핏','fit','slim'),('- 핏','레귤러 핏','fit','regular'),('- 핏','여유있는 핏','fit','relaxed'),
    ('- 팬츠 실루엣','스트레이트','silhouette','straight'),('- 팬츠 실루엣','테이퍼드','silhouette','tapered'),
    ('- 팬츠 실루엣','배럴','silhouette','barrel'),('- 안감','없음','lining','absent'),('- 안감','있음','lining','present'),
    ('- 밑위길이','하이라이즈','rise','high'),('- 밑위길이','미들라이즈','rise','mid')
  ), selected as (
    select attribute,val from facts join vocab using(k,v)
    union all
    select 'bodyFill','downFeather' from verified
      where composition !~ '[<>\[\]]' and composition not like '%옵션%'
      and composition ~ '(^|/ *)충전재: 몸판: [1-9][0-9]?% 솜털, [1-9][0-9]?% 깃털(/|$)'
      and regexp_count(composition,'충전재: 몸판:')=1
  )
  select coalesce(jsonb_object_agg(attribute,jsonb_build_object('value',val,'source','retailer')),'{}'::jsonb) from selected
$$;

create or replace function public.fitmatch_fit_evidence_v2(
  p_request_id uuid, p_product_id uuid, p_variant_id uuid, p_requested_group text default null
)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=fitmatch_vnext.fit_caller_v2(); payload jsonb; preference text; intent text;
  subtype text; profiled boolean; attrs jsonb; items jsonb; brand text;
begin
  payload:=fitmatch_vnext.fit_evidence_v2(p_request_id,p_product_id,p_variant_id,p_requested_group);
  if (payload->>'owner_id')::uuid is distinct from u then raise exception 'owner mismatch'; end if;
  payload:=payload-'request_id'-'input_version';
  subtype:=coalesce(payload#>>'{classification,detailed_garment_type_code}',payload#>>'{classification,garment_type_code}');
  select fit,purpose into preference,intent from fitmatch_vnext.fit_intent_v2
    where owner_id=u and garment_type=subtype;
  profiled:=preference is not null;
  if not profiled then select fit into preference from fitmatch_vnext.fit_preferences_v2 where owner_id=u; end if;
  if preference is not null then
    payload:=jsonb_set(payload,'{user_preference}',jsonb_build_object('source','ownerExplicit','value',preference)||
      case when profiled then jsonb_build_object('scope','garmentType') else '{}'::jsonb end);
  end if;
  if intent is not null then
    payload:=payload||jsonb_build_object('wear_purpose',jsonb_build_object('source','ownerExplicit','value',intent));
  end if;
  select jsonb_agg(case when a.feedback is null then j else j||jsonb_build_object('area_feedback',a.feedback) end order by n)
    into items from jsonb_array_elements(payload->'garments') with ordinality x(j,n)
    left join lateral (
      select jsonb_object_agg(area,comfort) feedback from fitmatch_vnext.fit_area_feedback_v2
        where owner_id=u and item_id=(j->>'id')::uuid and item_revision=(j->>'revision')::timestamptz and comfort is not null
    ) a on true;
  if items is not null then payload:=jsonb_set(payload,'{garments}',items); end if;
  select p.brand_name,fitmatch_vnext.fit_design_attributes_v2(p.source_code,p.source_product_key,
    r.retailer_facts#>'{structured_facts,retailer_api}') into brand,attrs
    from fitmatch_vnext.products p left join fitmatch_vnext.product_ingestion_receipts r
    on r.product_id=p.id and r.source_code=p.source_code and r.source_product_key=p.source_product_key
      and r.processing_status='PROCESSED' and r.payload_fingerprint=p.source_extra->>'latest_ingestion_fingerprint'
      and r.retailer_facts#>'{structured_facts,retailer_api}'=p.source_extra#>'{structured_facts,retailer_api}'
    where p.id=p_product_id;
  payload:=payload||jsonb_build_object('brand_name',brand,'attribute_version','retailer-fields-1',
    'product_attributes',coalesce(attrs,'{}')||coalesce(payload->'product_attributes','{}'));
  return payload || jsonb_build_object('request_id',p_request_id,
    'input_version',encode(extensions.digest(payload::text,'sha256'),'hex'));
end $$;
revoke all on function fitmatch_vnext.fit_design_attributes_v2(text,text,jsonb) from public,anon,authenticated,service_role;
revoke all on function public.fitmatch_fit_evidence_v2(uuid,uuid,uuid,text),public.fitmatch_fit_intent_v2(text,text,text),
  public.fitmatch_fit_area_v2(uuid,timestamptz,text,text) from public,anon,authenticated,service_role;
grant execute on function public.fitmatch_fit_evidence_v2(uuid,uuid,uuid,text),public.fitmatch_fit_intent_v2(text,text,text),
  public.fitmatch_fit_area_v2(uuid,timestamptz,text,text) to authenticated;
notify pgrst,'reload schema';
