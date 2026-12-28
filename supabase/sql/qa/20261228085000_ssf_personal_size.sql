-- FitMatch QA only. This additive endpoint never changes the mappings of a
-- store, v2 history, direct comparisons or the global comparison policies.
DO $guard$
BEGIN
  IF current_setting('fitmatch.qa_target_ref',true) IS DISTINCT FROM 'hnkplvyegonlhumlejst'
    OR NOT EXISTS (SELECT FROM fitmatch_vnext.products WHERE source_code='eight_seconds'
      AND id='b368519e-4296-409c-bc73-cfd21325547c' AND source_product_key='GM0026101251636')
    OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='fitmatch_vnext.personal_size_v2(uuid,uuid,uuid,text)'::regprocedure)
      IS DISTINCT FROM '2edef49a56b5622a1a103330719b621b'
    OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='fitmatch_vnext.personal_size_decide_v2(text,text,jsonb,jsonb,boolean)'::regprocedure)
      IS DISTINCT FROM '528602ddc42fd051d5f175db9470d029'
  THEN RAISE EXCEPTION 'Expected reviewed FitMatch QA v2 dependencies'; END IF;
END
$guard$;

-- Part-specific description only. Never assigns a selected size, score or
-- purchase status. Only the authenticated wrapper supplies the approved facts.
CREATE FUNCTION fitmatch_vnext.ssf_width_hint_v1(snap jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path='' AS $hint$
WITH sizes AS (
  SELECT * FROM jsonb_to_recordset(snap->'sizes') AS s(id uuid,label text)
), eligible AS (
  SELECT * FROM jsonb_to_recordset(snap->'garments') AS i(id uuid,comfort text,fit text,measurements jsonb)
  WHERE (comfort='good' OR comfort IS NULL) AND snap->>'status'='missing_core'
    AND snap->>'source'='eight_seconds' AND snap->>'selected_size_id' IS NULL
), cohort AS MATERIALIZED (
  SELECT * FROM eligible WHERE comfort='good' OR NOT EXISTS (SELECT FROM eligible WHERE comfort='good')
), population AS (
  SELECT count(*) AS n, array_agg(id ORDER BY id) AS ids FROM cohort
  HAVING count(*)>0 AND count(DISTINCT coalesce(fit,'?'))=1
    AND count(DISTINCT id)=count(*) AND (SELECT count(DISTINCT id) FROM sizes)>=2
), facts AS MATERIALIZED (
  SELECT c.id,m.* FROM cohort c CROSS JOIN LATERAL jsonb_to_recordset(c.measurements)
    AS m(size_id uuid,code text,basis text,unit text,weight numeric,owned numeric,target numeric,mode text)
  JOIN sizes s ON s.id=m.size_id
  WHERE m.unit='cm' AND m.basis<>'' AND m.owned>0 AND m.owned<'Infinity'::numeric
    AND m.target>0 AND m.target<'Infinity'::numeric AND m.weight>0 AND m.weight<'Infinity'::numeric
    AND ((m.mode='CANONICAL' AND m.code IN ('waist_circumference','hip_circumference','chest_circumference',
      'outseam','front_rise','hem_width','hem_circumference','shoulder_width','sleeve_length'))
      OR (m.mode='SOURCE_NATIVE_OVERRIDE' AND m.code='source_total_length' AND m.basis='source_defined_total_length'))
), complete AS (
  SELECT id,code,basis,weight,min(owned) AS owned FROM facts GROUP BY id,code,basis,weight
  HAVING count(*)=(SELECT count(*) FROM sizes) AND count(DISTINCT size_id)=count(*) AND min(owned)=max(owned)
), axes AS (
  SELECT code,basis,weight,min(owned) lo,max(owned) hi,
    (percentile_cont(.5) WITHIN GROUP(ORDER BY owned))::numeric AS center
  FROM complete GROUP BY code,basis,weight
  HAVING count(*)=(SELECT n FROM population) AND count(DISTINCT id)=count(*)
), values_by_size AS (
  SELECT code,basis,size_id,min(target) AS target FROM facts JOIN axes USING(code,basis,weight)
  GROUP BY code,basis,size_id HAVING min(target)=max(target) AND count(*)=(SELECT n FROM population)
), gaps AS (
  SELECT *,target-lag(target) OVER (PARTITION BY code,basis ORDER BY target) AS gap FROM values_by_size
), steps AS (
  SELECT code,basis,greatest(2::numeric,(percentile_cont(.5) WITHIN GROUP(ORDER BY gap)
    FILTER (WHERE gap>0))::numeric) AS step FROM gaps GROUP BY code,basis
  HAVING count(*)=(SELECT count(*) FROM sizes)
), scored AS MATERIALIZED (
  SELECT a.*,v.size_id,v.target,v.target-a.center AS delta,s.step
  FROM axes a JOIN steps s USING(code,basis) JOIN values_by_size v USING(code,basis)
), best AS (
  SELECT *,dense_rank() OVER (ORDER BY abs(delta)) AS place FROM scored
  WHERE hi-lo<=step AND code=CASE
    WHEN snap->>'group_code' IN ('A','B','E') THEN 'chest_circumference'
    WHEN snap->>'group_code' IN ('C','D') AND EXISTS(SELECT FROM scored WHERE code='waist_circumference')
      THEN 'waist_circumference'
    WHEN snap->>'group_code' IN ('C','D') THEN 'hip_circumference' END
), gaps_to_check AS (
  SELECT array_remove(ARRAY[
    CASE WHEN NOT EXISTS (SELECT FROM scored WHERE code IN ('source_total_length','outseam')) THEN 'length' END,
    CASE WHEN snap->>'group_code' IN ('C','D') AND NOT EXISTS(SELECT FROM scored WHERE code='waist_circumference') THEN 'waist' END,
    CASE WHEN snap->>'group_code' IN ('C','D') AND NOT EXISTS(SELECT FROM scored WHERE code='hip_circumference') THEN 'hip' END,
    CASE WHEN snap->>'group_code'='E' AND NOT EXISTS(SELECT FROM scored WHERE code IN ('waist_circumference','hip_circumference')) THEN 'waist_or_hip' END
  ],NULL) AS missing
)
SELECT jsonb_build_object('method','ssf-width-v1','size_id',b.size_id,'code',b.code,'basis',b.basis,
    'center',b.center,'target',b.target,'delta',b.delta,'step',b.step,'item_ids',p.ids,'missing',g.missing,
    'caution_code',warning.code,'caution_delta',warning.delta)
  FROM best b CROSS JOIN population p CROSS JOIN gaps_to_check g
  LEFT JOIN LATERAL (SELECT code,delta FROM scored WHERE size_id=b.size_id AND code<>b.code
     AND abs(delta)>step ORDER BY abs(delta)/step DESC,code LIMIT 1) warning ON true
  WHERE b.place=1 AND (SELECT count(*) FROM best WHERE place=1)=1 AND cardinality(g.missing)>0
$hint$;

-- Resolve the original SSF chart length only inside an approved personal
-- preview. Both sides must have the same exact chart, parser version, row
-- identity, unit and one positive measurement. No conversion between rulers.
CREATE FUNCTION fitmatch_vnext.ssf_approved_lengths_v1(snap jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $lengths$
WITH items AS MATERIALIZED (
  SELECT i AS item,ci.id AS cid
  FROM jsonb_array_elements(snap->'garments') i
  JOIN fitmatch_vnext.closet_items ci ON ci.id=(i->>'id')::uuid
    AND ci.user_id=auth.uid() AND ci.deleted_at IS NULL AND ci.product_id=(i->>'product_id')::uuid
    AND ci.product_variant_id=(i->>'variant_id')::uuid AND ci.product_size_id=(i->>'size_id')::uuid
  JOIN fitmatch_vnext.closet_item_source_measurement_snapshots cs ON cs.closet_item_id=ci.id
    AND cs.product_id=ci.product_id AND cs.product_variant_id=ci.product_variant_id
    AND cs.product_size_id=ci.product_size_id AND cs.source_observation_id IS NOT NULL
  JOIN fitmatch_vnext.products p ON p.id=ci.product_id AND p.source_code='eight_seconds'
  WHERE ci.comparison_group_code=snap->>'group_code' AND nullif(i->>'authority','') IS NOT NULL
    AND NOT EXISTS (SELECT FROM jsonb_array_elements(i->'measurements') m WHERE m->>'code' IN
        ('back_length','total_length','source_total_length','outseam','front_length_shoulder_to_hem'))
), targets AS MATERIALIZED (
  SELECT s.id AS sid FROM jsonb_array_elements(snap->'sizes') t
  JOIN fitmatch_vnext.product_sizes s ON s.id=(t->>'id')::uuid AND s.size_label=t->>'label'
  JOIN fitmatch_vnext.product_variants v ON v.id=s.variant_id AND v.id=(snap->>'variant_id')::uuid
  JOIN fitmatch_vnext.products p ON p.id=v.product_id AND p.id=(snap->>'product_id')::uuid
    AND p.source_code='eight_seconds'
), raw AS (
  SELECT i.cid, NULL::uuid sid,r.raw_code,r.raw_label,r.raw_value,r.raw_unit_code,r.parser_code,r.evidence_payload AS proof
    FROM items i JOIN fitmatch_vnext.closet_item_source_measurements r ON r.closet_item_id=i.cid
    WHERE r.source_code='eight_seconds'
  UNION ALL
  SELECT NULL,t.sid,r.raw_code,r.raw_label,r.raw_value,r.raw_unit_code,r.parser_code,r.evidence_payload->'retailer_evidence'
    FROM targets t JOIN fitmatch_vnext.product_size_measurements r ON r.product_size_id=t.sid AND r.is_current
), charts AS (
  SELECT *,proof->>'method_profile' AS ruler,count(*) OVER (PARTITION BY cid,sid) AS copies
  FROM raw WHERE raw_label IN ('옷길이','옷길이(아웃심)') OR raw_code IN ('옷길이','옷길이(아웃심)')
), verified AS MATERIALIZED (
  SELECT * FROM charts
   WHERE copies=1 AND raw_code=raw_label AND raw_unit_code='cm' AND raw_value>0 AND raw_value<'Infinity'::numeric
     AND parser_code='eight_seconds' AND proof->>'method_source'=parser_code
     AND proof->>'mapping_version'='eight_seconds_real_size_v1'
     AND proof->>'input_source'='imported_size_chart' AND proof->>'evidence_level'='official_text'
     AND proof->>'source_schema_version' ~ '^fitmatch-observed-table-v1:[a-f0-9]{64}$'
     AND (snap->>'group_code',ruler,raw_label) IN (VALUES
       ('A','eight_seconds:realSize:pc_03_size_knit_kr_230523.png','옷길이'),
       ('A','eight_seconds:realSize:Size_PC_A10A05A20A03_kr_240521.png','옷길이'),
       ('B','eight_seconds:realSize:pc_03_size_knit_kr_230523.png','옷길이'),
       ('B','eight_seconds:realSize:pc_05_size_outer_kr_240521.png','옷길이'),
       ('B','eight_seconds:realSize:Size_PC_A10A03A05_kr_240521.png','옷길이'),
       ('B','eight_seconds:realSize:Size_PC_A10A05A08_kr_240521.png','옷길이'),
       ('D','eight_seconds:realSize:pc_07_size_skirt_kr_230523.png','옷길이(아웃심)'),
       ('E','eight_seconds:realSize:pc_01_size_dress_kr_230523.png','옷길이'))
), facts AS (
  SELECT i.cid,jsonb_agg(jsonb_build_object('size_id',t.sid,'code','source_total_length',
    'basis','source_defined_total_length','unit','cm','owned',r.raw_value,'target',t.raw_value,
    'mode','SOURCE_NATIVE_OVERRIDE','weight',cm.weight,'policy_code',cm.comparison_policy_code,
    'policy_version',q.version,'policy_checksum',q.checksum,'source_method',r.ruler,
    'raw_code',r.raw_code,'source_policy','ssf-ruler-v1',
    'owned_schema',r.proof->>'source_schema_version','target_schema',t.proof->>'source_schema_version') ORDER BY t.sid) AS lengths
  FROM items i JOIN verified r ON r.cid=i.cid
  JOIN verified t ON t.sid IS NOT NULL AND t.ruler=r.ruler AND t.raw_code=r.raw_code
  JOIN LATERAL (
    SELECT DISTINCT m->>'policy_code' policy,m->>'policy_version' version,m->>'policy_checksum' checksum
    FROM jsonb_array_elements(i.item->'measurements') m WHERE m->>'size_id'=t.sid::text
      AND m->>'mode'='CANONICAL' AND m->>'unit'='cm'
  ) q ON true
  JOIN fitmatch_vnext.comparison_policies cp ON cp.policy_code=q.policy AND cp.is_active
    AND cp.policy_version=q.version AND cp.policy_checksum=q.checksum
  JOIN fitmatch_vnext.comparison_metrics cm ON cm.comparison_policy_code=q.policy AND cm.is_active
    AND cm.metric_mode='CANONICAL' AND cm.fitmatch_measurement_code='total_length' AND cm.weight>0
  WHERE (snap->>'group_code',q.policy) IN (VALUES ('A','tshirt'),('B','unclassified_outerwear'),('D','skirt'),('E','dress'))
  GROUP BY i.cid HAVING count(*)=jsonb_array_length(snap->'sizes') AND count(DISTINCT t.sid)=count(*)
)
SELECT coalesce(jsonb_agg(CASE WHEN f.lengths IS NULL THEN entry
  ELSE jsonb_set(entry,'{measurements}',(entry->'measurements')||f.lengths) END ORDER BY ord),'[]'::jsonb)
FROM jsonb_array_elements(snap->'garments') WITH ORDINALITY g(entry,ord)
LEFT JOIN facts f ON f.cid=(entry->>'id')::uuid
$lengths$;

CREATE FUNCTION fitmatch_vnext.personal_size_v3(
  p_request_id uuid,p_product_id uuid,p_variant_id uuid,p_requested_group text DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $recommend$
DECLARE
  caller uuid := auth.uid();
  base jsonb;
  enriched jsonb;
  scored jsonb;
  suggestion jsonb;
  winner jsonb;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='42501'; END IF;
  -- v2 checks target, selected group, membership, owner, retry identity and
  -- holds the shared request lock. Only v2 deferrals can reach this branch.
  base:=fitmatch_vnext.personal_size_v2(p_request_id,p_product_id,p_variant_id,p_requested_group);
  IF base->>'source' IS DISTINCT FROM 'eight_seconds' OR base->>'status' IS DISTINCT FROM 'missing_core'
    OR base->>'requested_group' IS NOT NULL OR base->>'group_code' NOT IN ('A','B','C','D','E')
    OR jsonb_array_length(base->'sizes')<2 OR jsonb_array_length(base->'garments')=0 THEN RETURN base; END IF;
  IF (base->>'owner_id')::uuid IS DISTINCT FROM caller OR (base->>'request_id')::uuid IS DISTINCT FROM p_request_id
    OR (base->>'product_id')::uuid IS DISTINCT FROM p_product_id OR (base->>'variant_id')::uuid IS DISTINCT FROM p_variant_id
    THEN RAISE EXCEPTION 'Invalid source snapshot'; END IF;
  enriched:=fitmatch_vnext.ssf_approved_lengths_v1(base);
  IF enriched IS DISTINCT FROM base->'garments' THEN
    scored:=fitmatch_vnext.personal_size_decide_v2(base->>'group_code',base#>>'{classification,garment_type_code}',
      base->'sizes',enriched,true);
    -- Preserve v2's additional safeguards when the cohort is one unrated item.
    IF scored->>'status'='reference' AND jsonb_array_length(scored->'used_ids')=1 THEN
      SELECT item INTO winner FROM jsonb_array_elements(scored->'results') item
        WHERE item->>'size_id'=scored->>'selected_size_id' AND item->>'ranking'='1';
      IF winner IS NULL OR EXISTS (SELECT FROM jsonb_array_elements(winner->'metrics') m
          WHERE m->>'code' IN ('chest_width','chest_circumference','waist_width','waist_circumference',
                                'hip_width','hip_circumference') AND m->'warning'='true'::jsonb)
      THEN scored:=scored||jsonb_build_object('status','large_difference','selected_size_id',null);
      ELSIF jsonb_array_length(scored->'matches') IS DISTINCT FROM 1 OR
          scored#>>'{matches,0,id}' IS DISTINCT FROM scored#>>'{used_ids,0}' OR
          scored#>>'{matches,0,size_id}' IS DISTINCT FROM scored->>'selected_size_id'
      THEN RETURN base;
      ELSE scored:=scored||jsonb_build_object('single_reference','single-measurements-v1');
      END IF;
    END IF;
    base:=base||scored||jsonb_build_object('garments',enriched,'source_policy','ssf-ruler-v1');
    IF base->>'status' IN ('recommended','reference') THEN
      IF jsonb_array_length(base->'results') IS DISTINCT FROM jsonb_array_length(base->'sizes')
         OR NOT fitmatch_vnext.personal_size_core_v1(base->>'group_code',
              ARRAY(SELECT a->>'code' FROM jsonb_array_elements(base->'axes') a))
        THEN RAISE EXCEPTION 'Incomplete source measurement coverage'; END IF;
      INSERT INTO fitmatch_vnext.personal_size_history(owner_id,request_id,snapshot) VALUES(caller,p_request_id,base);
    END IF;
  END IF;
  IF base->>'status'='missing_core' THEN
    suggestion:=fitmatch_vnext.ssf_width_hint_v1(base);
    IF suggestion IS NOT NULL THEN base:=base||jsonb_build_object('width_hint',suggestion); END IF;
  END IF;
  RETURN base;
END
$recommend$;

CREATE FUNCTION public.fitmatch_personal_size_v3(
  p_request_id uuid,p_product_id uuid,p_variant_id uuid,p_requested_group text DEFAULT NULL
) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $public$
  SELECT fitmatch_vnext.personal_size_v3(p_request_id,p_product_id,p_variant_id,p_requested_group)
$public$;
REVOKE ALL ON FUNCTION fitmatch_vnext.ssf_width_hint_v1(jsonb),
  fitmatch_vnext.ssf_approved_lengths_v1(jsonb),fitmatch_vnext.personal_size_v3(uuid,uuid,uuid,text),
  public.fitmatch_personal_size_v3(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION fitmatch_vnext.personal_size_v3(uuid,uuid,uuid,text),
  public.fitmatch_personal_size_v3(uuid,uuid,uuid,text) TO authenticated;
NOTIFY pgrst,'reload schema';
