-- FitMatch 1.3, review/apply separately. Only the three UNIQLO API identity
-- comparisons in the 1.2 baseline change. Keep existing keys, rows and grants.
begin;
do $migration$
declare
  target record;
  definition text;
  old_expression text;
  new_expression constant text := $expr$(case
      when product_row.source_product_key ~ '^E[0-9]{6}$'
        then product_row.source_product_key || '-000'
      when product_row.source_product_key ~ '^E[0-9]{6}-[0-9]{3}$'
        and right(product_row.source_product_key, 4) <> '-000'
        then product_row.source_product_key
    end)$expr$;
begin
  for target in select * from (values
    ('fitmatch_vnext.classification_decision(text,text)'::regprocedure,
     'c8cc257a2e2eaface85beae5cf593dd4', $old$product_row.source_product_key||'-000'$old$, 2),
    ('fitmatch_vnext.product_comparison_group(uuid)'::regprocedure,
     '66ccc6238f82a74f008e43e696398c92', $old$product_row.source_product_key || '-000'$old$, 1)
  ) as functions(signature, expected_body, expression, occurrences)
  loop
    old_expression := target.expression;
    select pg_get_functiondef(oid) into strict definition
      from pg_proc where oid = target.signature and md5(prosrc) = target.expected_body;
    if cardinality(string_to_array(definition, old_expression)) <> target.occurrences + 1 then
      raise exception 'Unexpected UNIQLO identity comparisons in %', target.signature;
    end if;
    -- An invalid source key yields NULL. A missing receipt ID must still fail.
    if target.signature = 'fitmatch_vnext.classification_decision(text,text)'::regprocedure then
      definition := replace(definition,
        $old$IF api_product->>'productId' IS DISTINCT FROM $old$ || old_expression,
        $new$IF api_product->>'productId' IS NULL OR api_product->>'productId' IS DISTINCT FROM $new$ || old_expression);
    end if;
    execute replace(definition, old_expression, new_expression);
  end loop;
end
$migration$;
commit;
