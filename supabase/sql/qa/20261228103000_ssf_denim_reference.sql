-- QA only. Approximate shopping advice for published SSF denim vs MUSINSA pants.
-- This result is never an authorized direct comparison or a saved size decision.
DO $guard$
BEGIN
  IF to_regprocedure('public.fitmatch_personal_size_v3(uuid,uuid,uuid,text)') IS NULL
     OR NOT EXISTS (SELECT FROM fitmatch_vnext.products
       WHERE id='b368519e-4296-409c-bc73-cfd21325547c' AND source_product_key='GM0026101251636'
         AND source_code='eight_seconds') THEN
    RAISE EXCEPTION 'Expected the FitMatch QA SSF setup';
  END IF;
END
$guard$;

CREATE FUNCTION fitmatch_vnext.ssf_denim_reference_v1(
  owned_waist numeric, owned_hip numeric, owned_outseam numeric, sizes jsonb
)
RETURNS jsonb LANGUAGE sql IMMUTABLE STRICT SET search_path='' AS $rule$
WITH chart AS (
  SELECT * FROM jsonb_to_recordset(sizes) AS s(id uuid, waist numeric, hip numeric, outseam numeric)
), distances AS (
  SELECT id, waist/2-owned_waist AS waist_delta, hip/2-owned_hip AS hip_delta,
    outseam-owned_outseam AS length_delta
  FROM chart
  WHERE waist BETWEEN 50 AND 180 AND hip BETWEEN 60 AND 200 AND outseam BETWEEN 40 AND 150
    AND owned_waist BETWEEN 25 AND 90 AND owned_hip BETWEEN 30 AND 100 AND owned_outseam BETWEEN 40 AND 150
), ranked AS (
  SELECT *, dense_rank() OVER (ORDER BY
    abs(waist_delta)*1.25 + abs(hip_delta) + greatest(-hip_delta,0) + abs(length_delta)*0.15
  ) AS rank FROM distances
)
SELECT jsonb_build_object('size_id',id,'waist_delta',waist_delta,'hip_delta',hip_delta,'length_delta',length_delta)
FROM ranked
WHERE rank=1 AND (SELECT count(*) FROM ranked WHERE rank=1)=1
  AND (SELECT count(DISTINCT id) FROM distances)=jsonb_array_length(sizes)
  AND jsonb_array_length(sizes)>=2
  AND abs(waist_delta)<=3 AND abs(hip_delta)<=3 AND abs(length_delta)<=8
$rule$;

CREATE FUNCTION public.fitmatch_personal_size_v4(
  p_request_id uuid,p_product_id uuid,p_variant_id uuid,p_requested_group text DEFAULT NULL
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $recommend$
DECLARE
  caller uuid:=auth.uid();
  base jsonb;
  item jsonb;
  advice jsonb;
  chart jsonb;
  waist numeric;
  hip numeric;
  outseam numeric;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='42501'; END IF;
  base:=public.fitmatch_personal_size_v3(p_request_id,p_product_id,p_variant_id,p_requested_group);
  IF base->>'status' IS DISTINCT FROM 'missing_core' OR base->>'source' IS DISTINCT FROM 'eight_seconds'
     OR base->>'group_code' IS DISTINCT FROM 'C' OR p_requested_group IS NOT NULL
     OR base ? 'width_hint'
     OR (base->>'owner_id')::uuid IS DISTINCT FROM caller
     OR (base->>'product_id')::uuid IS DISTINCT FROM p_product_id
     OR (base->>'variant_id')::uuid IS DISTINCT FROM p_variant_id
     OR (base->>'request_id')::uuid IS DISTINCT FROM p_request_id
     OR jsonb_array_length(base->'garments') IS DISTINCT FROM 1 THEN RETURN base; END IF;
  item:=base#>'{garments,0}';

  SELECT max(m.value) FILTER (WHERE m.fitmatch_measurement_code='waist_width'),
         max(m.value) FILTER (WHERE m.fitmatch_measurement_code='hip_width'),
         max(m.value) FILTER (WHERE m.fitmatch_measurement_code='outseam')
  INTO waist,hip,outseam
  FROM fitmatch_vnext.closet_items ci
  JOIN fitmatch_vnext.products p ON p.id=ci.product_id AND p.source_code='musinsa'
  JOIN fitmatch_vnext.closet_item_measurements m ON m.closet_item_id=ci.id
  JOIN fitmatch_vnext.closet_item_source_measurement_snapshots cs ON cs.closet_item_id=ci.id
    AND cs.product_id=ci.product_id AND cs.product_variant_id=ci.product_variant_id
    AND cs.product_size_id=ci.product_size_id AND cs.source_observation_id IS NOT NULL
  WHERE ci.id=(item->>'id')::uuid AND ci.user_id=caller AND ci.deleted_at IS NULL
    AND ci.comparison_group_code='C' AND (ci.wear_comfort IS NULL OR ci.wear_comfort='good')
    AND ci.product_id=(item->>'product_id')::uuid AND ci.product_variant_id=(item->>'variant_id')::uuid
    AND ci.product_size_id=(item->>'size_id')::uuid AND nullif(item->>'authority','') IS NOT NULL
    AND lower(m.unit_code)='cm' AND m.value_source='RETAILER_SNAPSHOT'
    AND (m.fitmatch_measurement_code,m.raw_label_snapshot) IN (
      ('waist_width','musinsa.waist_width.waist_edge_to_edge'),
      ('hip_width','musinsa.hip_width.hip_at_widest'),
      ('outseam','musinsa.outseam.waist_to_outer_hem'))
    AND EXISTS (
      SELECT FROM fitmatch_vnext.closet_item_source_measurements raw
      WHERE raw.closet_item_id=ci.id AND raw.source_code='musinsa' AND raw.parser_code='actual_size'
        AND (m.fitmatch_measurement_code,raw.raw_label) IN
          (('waist_width','허리단면'),('hip_width','엉덩이단면'),('outseam','총장'))
        AND raw.raw_value=m.value AND lower(raw.raw_unit_code)='cm'
    )
  HAVING count(*)=3 AND count(DISTINCT m.fitmatch_measurement_code)=3;
  IF waist IS NULL OR hip IS NULL OR outseam IS NULL THEN RETURN base; END IF;

  WITH chart_rows AS (
    SELECT s.id,
      max(m.raw_value) FILTER (WHERE m.raw_label='허리둘레') AS waist,
      max(m.raw_value) FILTER (WHERE m.raw_label='엉덩이둘레') AS hip,
      max(m.raw_value) FILTER (WHERE m.raw_label='옷길이(아웃심)') AS outseam
    FROM jsonb_array_elements(base->'sizes') z
    JOIN fitmatch_vnext.product_sizes s ON s.id=(z->>'id')::uuid AND s.variant_id=p_variant_id
    JOIN fitmatch_vnext.product_size_measurements m ON m.product_size_id=s.id AND m.is_current
    WHERE m.parser_code='eight_seconds' AND lower(m.raw_unit_code)='cm' AND m.raw_code=m.raw_label
      AND m.raw_label IN ('허리둘레','엉덩이둘레','옷길이(아웃심)')
      AND m.evidence_payload#>>'{retailer_evidence,method_profile}'=
        'eight_seconds:realSize:Size_PC_A10A03A10_kr_230523.png'
      AND m.evidence_payload#>>'{retailer_evidence,mapping_version}'='eight_seconds_real_size_v1'
      AND m.evidence_payload#>>'{retailer_evidence,input_source}'='imported_size_chart'
      AND m.evidence_payload#>>'{retailer_evidence,evidence_level}'='official_text'
    GROUP BY s.id HAVING count(*)=3 AND count(DISTINCT m.raw_label)=3
  ) SELECT jsonb_agg(to_jsonb(chart_rows)) INTO chart FROM chart_rows;
  IF jsonb_array_length(chart) IS DISTINCT FROM jsonb_array_length(base->'sizes') THEN RETURN base; END IF;
  advice:=fitmatch_vnext.ssf_denim_reference_v1(waist,hip,outseam,chart);
  IF advice IS NULL THEN RETURN base; END IF;
  RETURN base||jsonb_build_object('denim_reference',advice||jsonb_build_object(
    'method','ssf-denim-reference-v1','item_id',item->>'id'));
END
$recommend$;

DO $regression$
DECLARE
  chart jsonb;
  pick jsonb;
BEGIN
  SELECT jsonb_agg(jsonb_build_object('id',lpad(n::text,32,'0')::uuid,
      'waist',w,'hip',h,'outseam',l)) INTO chart
  FROM (VALUES (74,76,96,104),(76,78.5,98.5,104),(78,81,101,105),(80,83.5,103.5,106),
      (82,86,106,106),(84,89,109,107),(86,92,112,108)) sizes(n,w,h,l);
  pick:=fitmatch_vnext.ssf_denim_reference_v1(41.5,54,102,chart);
  IF (pick->>'size_id')::uuid IS DISTINCT FROM lpad('82',32,'0')::uuid
     OR (pick->>'length_delta')::numeric IS DISTINCT FROM 4::numeric
     OR fitmatch_vnext.ssf_denim_reference_v1(41.5,54,72,chart) IS NOT NULL
     OR fitmatch_vnext.ssf_denim_reference_v1(41.5,54,102,chart||jsonb_build_array(chart->0)) IS NOT NULL
     OR fitmatch_vnext.ssf_denim_reference_v1(41.5,54,102,
       jsonb_build_array(chart->0,jsonb_set(chart->0,'{id}',to_jsonb(lpad('1',32,'0')::uuid)))) IS NOT NULL
  THEN RAISE EXCEPTION 'SSF denominator and score regression'; END IF;
END
$regression$;

REVOKE ALL ON FUNCTION fitmatch_vnext.ssf_denim_reference_v1(numeric,numeric,numeric,jsonb),
  public.fitmatch_personal_size_v4(uuid,uuid,uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fitmatch_personal_size_v4(uuid,uuid,uuid,text) TO authenticated;
NOTIFY pgrst, 'reload schema';
