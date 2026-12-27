-- Development QA only. Restore the existing group owner boundary without
-- granting direct table writes or changing the public invoker's privileges.
do $guard$
begin
    if to_regprocedure('fitmatch_vnext.update_closet_item_with_group_for_swift(uuid,jsonb)') is null
       or to_regprocedure('public.fitmatch_vnext_update_closet_item(uuid,jsonb)') is null then
        raise exception 'Expected existing update owners';
    end if;
end
$guard$;

create or replace function fitmatch_vnext.update_closet_item_with_group_for_swift(
    p_closet_item_id uuid, p_request jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $owner$
declare
    request_value jsonb := p_request;
    result_value jsonb;
    product_id_value uuid;
    group_tuple jsonb;
    generated_group_tuple boolean := false;
    group_value jsonb;
begin
    if auth.uid() is null then
        raise exception 'Authentication required' using errcode = '42501';
    end if;
    perform 1 from fitmatch_vnext.closet_items
     where id = p_closet_item_id and user_id = auth.uid() and deleted_at is null
     for update;
    if not found then
        raise exception 'Closet item not found or not owned' using errcode = '42501';
    end if;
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
           and user_id = auth.uid() and deleted_at is null;
    end if;

    group_value := fitmatch_vnext.apply_closet_comparison_group(
        p_closet_item_id,
        nullif(btrim(p_request ->> 'comparison_group_code'), ''),
        p_request ? 'comparison_group_code'
    );
    return result_value || jsonb_build_object('comparison_group', group_value);
end
$owner$;

create or replace function public.fitmatch_vnext_update_closet_item(
    p_closet_item_id uuid, p_request jsonb
) returns jsonb language plpgsql security invoker set search_path = '' as $entry$
declare
    result_value jsonb;
begin
    result_value := fitmatch_vnext.update_closet_item_with_group_for_swift(
        p_closet_item_id, p_request - array['wear_comfort', 'wear_fit']
    );
    if p_request ?| array['wear_comfort', 'wear_fit'] then
        perform public.fitmatch_vnext_update_closet_wear_feedback(
            p_closet_item_id,
            (select jsonb_object_agg(field.key, field.value)
             from jsonb_each(p_request) field
             where field.key in ('wear_comfort', 'wear_fit'))
        );
    end if;
    return result_value;
end
$entry$;
