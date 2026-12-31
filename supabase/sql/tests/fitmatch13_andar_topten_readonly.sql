-- FitMatch QA only, after 20261229203100 and 20261229203200.
-- Expect zero rows. No account data or authorization overrides required.
with expected(source, parser, label, category, code) as (
    values
      ('topten','topten','가슴둘레','tops','chest_circumference'),
      ('topten','topten','가슴둘레','outerwear','chest_circumference'),
      ('topten','topten','허리둘레','bottoms','waist_circumference'),
      ('topten','topten','엉덩이둘레','bottoms','hip_circumference'),
      ('topten','topten_verified_diagram','어깨너비','tops','shoulder_width'),
      ('topten','topten_verified_diagram','어깨너비','outerwear','shoulder_width'),
      ('topten','topten_verified_diagram','소매길이','tops','sleeve_length'),
      ('topten','topten_verified_diagram','소매길이','outerwear','sleeve_length'),
      ('topten','topten_verified_diagram','총기장(인심)','bottoms','inseam'),
      ('topten','topten','어깨너비','tops',null),
      ('topten','topten','소매길이','outerwear',null),
      ('topten','topten','총기장(인심)','bottoms',null),
      ('topten','topten','총기장','bottoms',null),
      ('topten','topten','허리둘레','tops',null),
      ('andar','andar','밑단둘레','underwear',null),
      ('andar','andar','밑단둘레 (후크제외)','underwear',null),
      ('andar','andar_bra_band_hook_excluded','밑단둘레 (후크제외)','underwear','andar_bra_band_hook_excluded'),
      ('andar','andar_bra_band_closed','밑단둘레','underwear','andar_bra_band_closed'),
      ('andar','andar_bra_band_coverfit','밑단둘레','underwear','andar_bra_band_coverfit'),
      ('andar','andar_bra_band_offshoulder','밑단둘레','underwear','andar_bra_band_offshoulder'),
      ('andar','andar_bra_band_closed','밑단둘레','tops',null),
      ('andar','andar_bra_band_hook_excluded','밑단둘레','underwear',null),
      ('andar','andar_bra_band_closed','밑단둘레 (후크제외)','underwear',null)
), checked as materialized (
    select *, fitmatch_vnext.resolve_measurement(source, parser, label, label, null, category, 62) result
    from expected
)
select source, parser, label, category, code expected_code,
       result->>'fitmatch_measurement_code' actual_code, result->>'resolution_status' status
from checked
where result->>'fitmatch_measurement_code' is distinct from code
   or result->>'resolution_status' is distinct from case when code is null then 'UNMAPPED' else 'RESOLVED' end;
