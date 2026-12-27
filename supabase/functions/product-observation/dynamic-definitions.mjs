// The model defines meaning; the server owns the stable identity and arithmetic.
const keyPattern=/^[a-z][a-z0-9_]{2,100}$/;
const representations=new Set(['FLAT_WIDTH','CIRCUMFERENCE','LENGTH','HEIGHT','DEPTH']);
const nonempty=x=>typeof x==='string'&&x.trim().length>0&&x.length<=1200;
export async function semanticCode(key,basis,representation,component){
 const bytes=new TextEncoder().encode(JSON.stringify([key,basis,representation,component]));
 return 'ai_'+Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)),x=>x.toString(16).padStart(2,'0')).join('');
}
export async function materializeDefinitions(result, vocabulary, reject){
 const declared=new Map();
 if(!Array.isArray(result.new_definitions)||result.new_definitions.length>80) reject('invalid_dynamic_definitions');
 for(const d of result.new_definitions){
  if(!keyPattern.test(d.semantic_key)||!keyPattern.test(d.basis)||!representations.has(d.representation)||d.component!=='garment'
   ||!['display_name','definition','body_region','start_point','end_point'].every(k=>nonempty(d[k]))||declared.has(d.semantic_key)) reject('invalid_dynamic_definition');
  declared.set(d.semantic_key,d);
 }
 const measurements=[];
 for(const row of result.measurements){
  if(row.status!=='resolved'){measurements.push(row);continue;}
  const known=row.canonical_code?vocabulary.find(v=>v.measurement_code===row.canonical_code):null;
  let descriptor=known?.dynamic_definition;
  if(!descriptor){
   const d=known?{semantic_key:'canonical_'+row.canonical_code,display_name:known.display_name??row.definition,definition:known.description||row.definition,body_region:row.body_region,start_point:row.start_point,end_point:row.end_point,basis:row.basis,representation:row.representation,component:row.component}:declared.get(row.semantic_key);
   if(!d||d.basis!==row.basis||d.representation!==row.representation||d.component!==row.component||(!known&&['body_region','start_point','end_point'].some(k=>d[k]!==row[k]))) reject('dynamic_definition_mismatch');
   if(!representations.has(d.representation)||d.component!=='garment') reject('unsupported_dynamic_measurement');
   const code=await semanticCode(d.semantic_key,d.basis,d.representation,d.component);
   descriptor={code,definition_version:'fitmatch-ai-semantic-v1',display_name:d.display_name,definition:d.definition,
    semantic_key:d.semantic_key,basis_code:d.basis,unit_code:'cm',representation_code:d.representation,component_code:d.component,
    body_region:d.body_region,start_point:d.start_point,end_point:d.end_point,...(known?{canonical_code:row.canonical_code}:{})};
  }
  if(descriptor.basis_code!==row.basis||descriptor.representation_code!==row.representation||descriptor.component_code!==row.component) reject('dynamic_definition_mismatch');
  const factor={cm:1,mm:0.1,in:2.54,inch:2.54}[row.raw_unit_code];
  if(!factor) reject('unsupported_dynamic_unit');
  measurements.push({...row,canonical_code:row.canonical_code??descriptor.code,canonical_value:row.raw_value*factor,
   canonical_basis:row.basis,canonical_unit:'cm',dynamic_definition:descriptor});
 }
 return {...result,measurements};
}
