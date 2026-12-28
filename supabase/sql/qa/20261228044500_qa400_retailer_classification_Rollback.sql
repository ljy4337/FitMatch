-- QA only. Review the maintained snapshots before running an approved
-- rollback with the same single-transaction QA connection and SET LOCAL.
-- Removes only the verified reference definitions introduced by this file.
-- The observation, measurement, closet and recommendation rows stay stored.

DO $qa_only$
BEGIN
  IF current_setting('fitmatch.qa_target_ref', true) IS DISTINCT FROM 'hnkplvyegonlhumlejst'
     OR NOT EXISTS (
       SELECT 1 FROM fitmatch_vnext.products
       WHERE id = 'b368519e-4296-409c-bc73-cfd21325547c'::uuid
         AND source_code = 'eight_seconds' AND source_product_key = 'GM0026101251636'
     ) OR NOT EXISTS (
       SELECT 1 FROM fitmatch_vnext.products
       WHERE id = '0ed4da08-eae9-476b-b6df-782d9bdadf6f'::uuid
         AND source_code = 'musinsa' AND source_product_key = '6411854'
     ) THEN
    RAISE EXCEPTION 'QA-only verified retailer replay dataset required';
  END IF;
END
$qa_only$;

-- Fail closed if a later install changed the resolver or references.
DO $rollback_verify$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'fitmatch_vnext.product_comparison_group(uuid)'::regprocedure)
     IS DISTINCT FROM '66ccc6238f82a74f008e43e696398c92' THEN
    RAISE EXCEPTION 'QA400 resolver changed; review before rollback';
  END IF;
  IF (SELECT count(*) FROM fitmatch_catalog.source_category_comparison_groups
      WHERE policy_version='retailer-comparison-groups-v3-seven-20260911' AND mapping_basis='QA400_EXACT_CATEGORY_20261228') <> 49 THEN
    RAISE EXCEPTION 'QA400 reference mapping set changed; review before rollback';
  END IF;
END
$rollback_verify$;

DELETE FROM fitmatch_catalog.source_category_comparison_groups AS m
USING (VALUES
    ('eight_seconds','eight_seconds:SFMA41A01A03','A'),
    ('eight_seconds','eight_seconds:SFMA41A03A01','A'),
    ('eight_seconds','eight_seconds:SFMA41A04A09','C'),
    ('eight_seconds','eight_seconds:SFMA41A05A01','D'),
    ('eight_seconds','eight_seconds:SFMA41A06A01','E'),
    ('eight_seconds','eight_seconds:SFMA41A07A02A01','B'),
    ('eight_seconds','eight_seconds:SFMA41A07A05','B'),
    ('eight_seconds','eight_seconds:SFMA41A07A07','B'),
    ('eight_seconds','eight_seconds:SFMA41A21A01','B'),
    ('eight_seconds','eight_seconds:SFMA42A03A01','A'),
    ('eight_seconds','eight_seconds:SFMA42A03A02','B'),
    ('eight_seconds','eight_seconds:SFMA42A04A06','C'),
    ('eight_seconds','eight_seconds:SFMA42A04A08','C'),
    ('eight_seconds','eight_seconds:SFMA42A05A02A01','B'),
    ('eight_seconds','eight_seconds:SFMA42A05A03A01','B'),
    ('eight_seconds','eight_seconds:SFMA42A05A05','B'),
    ('eight_seconds','eight_seconds:SFMA42A05A06','B'),
    ('musinsa','musinsa:100001','E'),
    ('musinsa','musinsa:100002','E'),
    ('musinsa','musinsa:100003','E'),
    ('musinsa','musinsa:100005','D'),
    ('musinsa','musinsa:100006','D'),
    ('uniqlo','uniqlo:57892:107542:107545:107556','B'),
    ('uniqlo','uniqlo:57892:107542:107549:107594','B'),
    ('uniqlo','uniqlo:57892:57959:57995:58146','A'),
    ('uniqlo','uniqlo:57892:57959:98231:98288','A'),
    ('uniqlo','uniqlo:57893:107543:107551:107613','C'),
    ('uniqlo','uniqlo:57893:107543:107552:107620','B'),
    ('uniqlo','uniqlo:57893:57966:58035:112644','B'),
    ('uniqlo','uniqlo:57893:57966:58035:153394','B'),
    ('uniqlo','uniqlo:57893:57966:58038:100397','B'),
    ('uniqlo','uniqlo:57893:57968:58048:58451','C'),
    ('uniqlo','uniqlo:57893:57968:58048:62686','C'),
    ('zara','zara:1:111:11446','E'),
    ('zara','zara:1:111:334','E'),
    ('zara','zara:1:115:11453','C'),
    ('zara','zara:1:2796:11447','A'),
    ('zara','zara:1:74:11452','E'),
    ('zara','zara:1:74:12094','E'),
    ('zara','zara:1:74:12267','E'),
    ('zara','zara:1:74:6866','E'),
    ('zara','zara:1:75:11281','D'),
    ('zara','zara:1:75:11445','D'),
    ('zara','zara:1:75:13812','D'),
    ('zara','zara:1:76:11442','A'),
    ('zara','zara:1:92:11453','C'),
    ('zara','zara:1:92:393','C'),
    ('zara','zara:2:2796:13522','A'),
    ('zara','zara:2:92:12458','C')
) AS active(source_code, source_category_key, group_code)
WHERE m.policy_version = 'retailer-comparison-groups-v3-seven-20260911' AND m.mapping_basis = 'QA400_EXACT_CATEGORY_20261228'
  AND m.source_code = active.source_code AND m.source_category_key = active.source_category_key
  AND m.group_code = active.group_code AND m.disposition = 'COMPARABLE';

DELETE FROM fitmatch_vnext.source_measurement_aliases AS a
USING (VALUES
    ('tops','가슴둘레','eight_seconds.chest_circumference.garment_chest_circumference'),
    ('tops','어깨너비','eight_seconds.shoulder_width.shoulder_seam_to_seam'),
    ('tops','소매길이','eight_seconds.sleeve_length.sleeve_shoulder_seam_to_cuff'),
    ('skirts','허리둘레','eight_seconds.waist_circumference.garment_waist_circumference'),
    ('skirts','엉덩이둘레','eight_seconds.hip_circumference.garment_hip_circumference'),
    ('skirts','밑단너비','eight_seconds.hem_width.hem_edge_to_edge'),
    ('dresses','가슴둘레','eight_seconds.chest_circumference.garment_chest_circumference'),
    ('dresses','허리둘레','eight_seconds.waist_circumference.garment_waist_circumference')
) AS active(category_code, raw_code, native_code)
WHERE a.source_code = 'eight_seconds' AND a.parser_code = 'eight_seconds'
  AND a.fitmatch_category_code = active.category_code AND a.raw_code = active.raw_code
  AND a.raw_label = active.raw_code AND a.source_measurement_code = active.native_code
  AND a.garment_type_code IS NULL AND a.priority = 10 AND a.is_active AND a.is_verified;

CREATE OR REPLACE FUNCTION fitmatch_vnext.product_comparison_group(p_product_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  product_row fitmatch_vnext.products%rowtype;
  mapping_row record;
  legacy_zara_key text;
  verified_alias boolean := false;
begin
  select * into product_row
  from fitmatch_vnext.products p where p.id = p_product_id;
  if not found then return null; end if;

  select o.group_code, o.disposition, o.source_category_key,
         'PRODUCT_OVERRIDE'::text as mapping_source
    into mapping_row
  from fitmatch_catalog.product_comparison_group_overrides o
  where o.policy_version = 'retailer-comparison-groups-v3-seven-20260911'
    and o.source_code = product_row.source_code
    and o.external_product_id = product_row.source_product_key
  limit 1;

  if not found then
    if product_row.source_code='zara'
       and nullif(product_row.source_extra->>'family_id','') is not null
       and nullif(product_row.source_extra->>'subfamily_id','') is not null then
      legacy_zara_key := 'zara-legacy:'
        || (product_row.source_extra->>'family_id') || ':'
        || (product_row.source_extra->>'subfamily_id');
    end if;

    select m.group_code, m.disposition, m.source_category_key,
           'RETAILER_CATEGORY'::text as mapping_source
      into mapping_row
    from fitmatch_catalog.source_category_comparison_groups m
    where m.policy_version = 'retailer-comparison-groups-v3-seven-20260911'
      and m.source_code = product_row.source_code
      and (
        -- Exact official category IDs precede presentation-path compatibility.
        (product_row.source_code = 'zara'
         and product_row.source_extra #>> '{structured_facts,retailer_api,details,product,id}' = product_row.source_product_key
         and m.source_category_key = concat('zara:',
           product_row.source_extra #>> '{structured_facts,retailer_api,details,product,section}', ':',
           product_row.source_extra #>> '{structured_facts,retailer_api,details,product,familyId}', ':',
           product_row.source_extra #>> '{structured_facts,retailer_api,details,product,subfamilyId}'))
        or array_to_string(m.category_path, ' > ') =
          product_row.source_extra ->> 'source_category_path'
        or array_to_string(
          m.category_path[2:cardinality(m.category_path)], ' > '
        ) = product_row.source_extra ->> 'source_category_path'
        -- Exact compatibility for two verified UNIQLO breadcrumb renames.
        -- Keep original paths and product overrides; never infer from a leaf/name.
        or (
          product_row.source_code = 'uniqlo'
          and m.source_category_key in (
            'uniqlo:57892:95354:95362:95381',
            'uniqlo:57892:95354:95362:95388'
          )
          and m.category_path[1:3] =
            ARRAY['WOMEN','셔츠 & 블라우스','셔츠 & 블라우스']::text[]
          and product_row.source_extra ->> 'source_category_path' in (
            array_to_string(ARRAY['셔츠 & 블라우스 & 폴로셔츠']
              || m.category_path[3:cardinality(m.category_path)], ' > '),
            array_to_string(ARRAY['WOMEN','셔츠 & 블라우스 & 폴로셔츠']
              || m.category_path[3:cardinality(m.category_path)], ' > ')
          )
        )
        or m.source_category_key = legacy_zara_key
      )
    order by case
      when product_row.source_code = 'zara'
        and product_row.source_extra #>> '{structured_facts,retailer_api,details,product,id}' = product_row.source_product_key
        and m.source_category_key = concat('zara:',
          product_row.source_extra #>> '{structured_facts,retailer_api,details,product,section}', ':',
          product_row.source_extra #>> '{structured_facts,retailer_api,details,product,familyId}', ':',
          product_row.source_extra #>> '{structured_facts,retailer_api,details,product,subfamilyId}') then 0
      when m.source_category_key=legacy_zara_key then 1 else 2 end
    limit 1;
  end if;

  -- UNIQLO's live breadcrumb uses '다운' for two paths recorded as
  -- '다운 & 패딩' in the comparison catalog. Match the complete path,
  -- optionally with the catalog's audience head, and require consensus.
  if not found and product_row.source_code = 'uniqlo' then
    select min(m.group_code) as group_code,
           min(m.disposition) as disposition,
           case when count(*) = 1 then min(m.source_category_key) end as source_category_key,
           'RETAILER_CATEGORY'::text as mapping_source
      into mapping_row
    from (values
      (array['아우터','다운','심리스'], array['아우터','다운 & 패딩','심리스']),
      (array['아우터','다운','재킷'], array['아우터','다운 & 패딩','재킷'])
    ) as alias(live_path, catalog_path)
    join fitmatch_catalog.source_category_comparison_groups m
      on m.policy_version = 'retailer-comparison-groups-v3-seven-20260911'
     and m.source_code = 'uniqlo'
     and m.category_path[1] in ('MEN','WOMEN')
     and m.category_path[2:cardinality(m.category_path)] = alias.catalog_path
    where product_row.source_extra ->> 'source_category_path' in (
      array_to_string(alias.live_path, ' > '),
      array_to_string(array[m.category_path[1]] || alias.live_path, ' > ')
    )
    having bool_and(m.disposition is not distinct from 'COMPARABLE'
                    and m.group_code is not distinct from 'B');
    verified_alias := found;
  end if;

  if not found then
    return jsonb_build_object(
      'status', 'REVIEW', 'group_code', null, 'display_name', null,
      'policy_version', 'retailer-comparison-groups-v3-seven-20260911',
      'mapping_source', 'UNMAPPED'
    );
  end if;

  return jsonb_build_object(
    'status', mapping_row.disposition,
    'group_code', case when mapping_row.group_code in ('A','B','C','D','E','F','G')
      then mapping_row.group_code else null end,
    'display_name', (select g.display_name from fitmatch_catalog.comparison_groups g
      where g.group_code = mapping_row.group_code),
    'policy_version', 'retailer-comparison-groups-v3-seven-20260911',
    'mapping_source', mapping_row.mapping_source,
    'source_category_key', mapping_row.source_category_key
  ) || case when verified_alias
    then jsonb_build_object('mapping_method', 'VERIFIED_CATEGORY_ALIAS')
    else '{}'::jsonb end;
end
$function$;
