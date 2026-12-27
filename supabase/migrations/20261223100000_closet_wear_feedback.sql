-- User observations are separate from retailer fit labels, satisfaction and
-- the legacy fit_preference_code. Existing rows stay NULL.
begin;

alter table fitmatch_vnext.closet_items
    add column wear_comfort text constraint closet_wear_comfort_valid
        check (wear_comfort in ('small', 'good', 'large')),
    add column wear_fit text constraint closet_wear_fit_valid
        check (wear_fit in ('slim', 'regular', 'semi_over', 'over'));

-- A dedicated owner-only patch avoids re-fetching a retailer or touching any
-- measurement on a quick edit. JSON null clears a field. Missing keys preserve it.
create or replace function public.fitmatch_vnext_update_closet_wear_feedback(
    p_closet_item_id uuid,
    p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
    caller_id uuid := auth.uid();
    current_comfort text;
    current_fit text;
    selected_comfort text;
    selected_fit text;
begin
    if caller_id is null then
        raise exception 'FM_CLOSET_WEAR_AUTH_REQUIRED' using errcode = '42501';
    end if;
    if jsonb_typeof(p_payload) is distinct from 'object' then
        raise exception 'FM_CLOSET_WEAR_INVALID_PATCH' using errcode = '22023';
    end if;
    if p_payload = '{}'::jsonb
       or p_payload - array['wear_comfort', 'wear_fit'] <> '{}'::jsonb then
        raise exception 'FM_CLOSET_WEAR_INVALID_PATCH' using errcode = '22023';
    end if;

    select ci.wear_comfort, ci.wear_fit
      into current_comfort, current_fit
    from fitmatch_vnext.closet_items ci
    where ci.id = p_closet_item_id
      and ci.user_id = caller_id
      and ci.deleted_at is null
    for update;
    if not found then
        raise exception 'FM_CLOSET_WEAR_ITEM_UNAVAILABLE' using errcode = '42501';
    end if;

    selected_comfort := case when p_payload ? 'wear_comfort'
        then p_payload ->> 'wear_comfort' else current_comfort end;
    selected_fit := case when p_payload ? 'wear_fit'
        then p_payload ->> 'wear_fit' else current_fit end;
    if (selected_comfort is not null and selected_comfort not in ('small', 'good', 'large'))
       or (selected_fit is not null and selected_fit not in ('slim', 'regular', 'semi_over', 'over')) then
        raise exception 'FM_CLOSET_WEAR_INVALID_VALUE' using errcode = '22023';
    end if;

    if selected_comfort is distinct from current_comfort
       or selected_fit is distinct from current_fit then
        update fitmatch_vnext.closet_items ci
           set wear_comfort = selected_comfort,
               wear_fit = selected_fit,
               updated_at = now()
         where ci.id = p_closet_item_id
           and ci.user_id = caller_id
           and ci.deleted_at is null;
    end if;

    return jsonb_build_object(
        'closet_item_id', p_closet_item_id,
        'wear_comfort', selected_comfort,
        'wear_fit', selected_fit
    );
end;
$function$;

revoke all on function public.fitmatch_vnext_update_closet_wear_feedback(uuid, jsonb)
    from public, anon, authenticated, service_role;
grant execute on function public.fitmatch_vnext_update_closet_wear_feedback(uuid, jsonb)
    to authenticated, service_role;

-- Both public list RPCs (list and exact item) share this projection. The
-- tombstone-aware sync receipt uses the public list RPC and obtains these fields.
create or replace function fitmatch_vnext.list_closet_items(p_closet_item_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
    prior_items jsonb;
begin
    prior_items := fitmatch_vnext.list_closet_items_detail_snapshot_base(p_closet_item_id);
    return coalesce((
        select jsonb_agg(item || jsonb_build_object(
            'closet_detail_code_snapshot', nullif(btrim(ci.closet_detail_code_snapshot), ''),
            'wear_comfort', ci.wear_comfort,
            'wear_fit', ci.wear_fit
        ) order by ordinal)
        from jsonb_array_elements(coalesce(prior_items, '[]'::jsonb))
            with ordinality rows(item, ordinal)
        join fitmatch_vnext.closet_items ci
          on ci.id = (item ->> 'id')::uuid
         and ci.user_id = auth.uid()
         and ci.deleted_at is null
    ), '[]'::jsonb);
end;
$function$;

-- Keep feedback in the established creation fingerprint. Replay returns the
-- existing item without writing its initial feedback over any later edit.
create or replace function public.fitmatch_vnext_upsert_closet_item(p_request jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $function$
declare
    result_value jsonb;
begin
    result_value := fitmatch_vnext.upsert_closet_item_with_group_for_swift(p_request);
    if p_request ?| array['wear_comfort', 'wear_fit']
       and result_value -> 'created' = 'true'::jsonb then
        perform public.fitmatch_vnext_update_closet_wear_feedback(
            coalesce(result_value ->> 'closet_item_id', result_value ->> 'item_id')::uuid,
            (select jsonb_object_agg(field.key, field.value)
             from jsonb_each(p_request) field
             where field.key in ('wear_comfort', 'wear_fit'))
        );
    end if;
    return result_value;
end;
$function$;

-- The deployed group/readiness and linked snapshot update remains the
-- authority for the full edit. Apply the independent feedback in the same transaction.
CREATE OR REPLACE FUNCTION public.fitmatch_vnext_update_closet_item(p_closet_item_id uuid, p_request jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
    request_value jsonb := p_request - array['wear_comfort', 'wear_fit'];
    result_value jsonb;
    product_id_value uuid;
    group_tuple jsonb;
    generated_group_tuple boolean := false;
    group_value jsonb;
begin
    -- Preserve the deployed public group authority wrapper. Only an exact
    -- observation-backed linked size switch is routed to the new private
    -- owner; all other paths retain their existing linked snapshot/manual
    -- behavior and the comparison-group projection.
    if request_value is not null
       and nullif(btrim(request_value ->> 'product_id'), '') is not null
       and request_value ? 'measurements' then
        product_id_value := (request_value ->> 'product_id')::uuid;
        if not request_value ? 'closet_classification_override' then
            group_tuple := fitmatch_vnext.comparison_group_tuple(
                product_id_value,
                nullif(btrim(request_value ->> 'comparison_group_code'), '')
            );
            if group_tuple is null then
                raise exception 'Comparison group selection required';
            end if;
            request_value := jsonb_set(
                request_value,
                '{closet_classification_override}',
                jsonb_build_object(
                    'audience_code', group_tuple ->> 'audience_code',
                    'category_code', group_tuple ->> 'category_code',
                    'garment_type_code', group_tuple ->> 'garment_type_code'
                ),
                true
            );
            generated_group_tuple := true;
        end if;

        -- Server-backed edits belong to the update owner, including same-size
        -- metadata edits. The legacy snapshot helper is creation-only.
        if nullif(btrim(request_value ->> 'source_observation_id'), '') is not null
           or coalesce((request_value ->> 'use_server_measurements')::boolean, false) then
            result_value := fitmatch_vnext.update_closet_item(
                p_closet_item_id,
                request_value
            );
        else
            result_value := fitmatch_vnext.apply_linked_closet_snapshot_for_swift(
                request_value,
                p_closet_item_id
            );
        end if;
    else
        result_value := fitmatch_vnext.update_closet_item(
            p_closet_item_id,
            request_value
        );
        perform fitmatch_vnext.set_closet_detail_snapshot_for_swift(
            p_closet_item_id,
            request_value
        );
    end if;

    if generated_group_tuple then
        update fitmatch_vnext.closet_items
           set classification_source = case when p_request ? 'comparison_group_code'
                    then 'USER_EDITED' else 'BACKEND' end,
               classification_resolver_version = 'comparison-group-v3',
               closet_detail_code_snapshot = null
         where id = p_closet_item_id
           and user_id = auth.uid();
    end if;

    group_value := fitmatch_vnext.apply_closet_comparison_group(
        p_closet_item_id,
        nullif(btrim(p_request ->> 'comparison_group_code'), ''),
        p_request ? 'comparison_group_code'
    );
    if p_request ?| array['wear_comfort', 'wear_fit'] then
        perform public.fitmatch_vnext_update_closet_wear_feedback(
            p_closet_item_id,
            (select jsonb_object_agg(field.key, field.value)
             from jsonb_each(p_request) field
             where field.key in ('wear_comfort', 'wear_fit'))
        );
    end if;
    return result_value || jsonb_build_object('comparison_group', group_value);
end
$function$
;

notify pgrst, 'reload schema';

commit;
