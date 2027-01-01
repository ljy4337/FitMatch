// Connect the real Edge entry point and RPCs with an in-process HTTP stub.
// No network permission, no stored credentials, no external PostgREST or AI.
import assert from "node:assert/strict"

const [socket,mode]=Deno.args
assert.match(socket,/^\/tmp\/fit-http-v2\.[A-Za-z0-9]+$/)
assert(["qa","production"].includes(mode))
const id=n=>"00000000-0000-4000-8000-"+String(n).padStart(12,"0")
const owner=id(901), other=id(902)
const server=mode==="qa"?"https://hnkplvyegonlhumlejst.supabase.co":"https://production.example.test"
const publicKey="synthetic-public", adminKey="synthetic-service"
for(const [name,value] of Object.entries({
  SUPABASE_URL:server,SUPABASE_ANON_KEY:publicKey,SUPABASE_SERVICE_ROLE_KEY:adminKey,
  FITMATCH_AI_KEY:"sk-proj-"+"z".repeat(32),FITMATCH_FIT_AI_ENABLED:"true",
})) Deno.env.set(name,value)

function sql(command) {
  const result=new Deno.Command("psql",{args:["-X","-qAt","-v","ON_ERROR_STOP=1",
    "-h",socket,"-U","postgres","-d","fitmatch_qa_regression","-c",command]}).outputSync()
  if(!result.success)throw Error(new TextDecoder().decode(result.stderr))
  const text=new TextDecoder().decode(result.stdout).trim()
  return text ? JSON.parse(text) : null
}
function rpc(name,params={},user=owner,service=false) {
  assert.match(name,/^fitmatch_fit_[a-z_]+_v2$/)
  const args=Object.entries(params).map(([field,value])=>{
    assert.match(field,/^p_[a-z_]+$/)
    const encoded=typeof value==="object"? JSON.stringify(value):String(value)
    return field+"=>"+(value==null?"null":"'"+encoded.replaceAll("'","''")+"'")
  })
  return sql(`set role ${service?"service_role":"authenticated"};
    set fitmatch.fixture_owner='${user}';select to_jsonb(public.${name}(${args.join(",")}));`)
}
const evidenceParams={p_request_id:crypto.randomUUID(),p_product_id:id(1),p_variant_id:id(19),p_requested_group:"B"}
const raw=rpc("fitmatch_fit_evidence_v2",evidenceParams)
assert.equal(raw.sizes.length,7)
assert.equal(rpc("fitmatch_fit_preference_v2",{p_fit:"over"}),true)
const explicit=rpc("fitmatch_fit_evidence_v2",evidenceParams)
assert.deepEqual(explicit.user_preference,{source:"ownerExplicit",value:"over"})
assert.notEqual(explicit.input_version,raw.input_version)
assert.equal(rpc("fitmatch_fit_evidence_v2",evidenceParams,other).user_preference,null)
assert.equal(rpc("fitmatch_fit_preference_v2",{p_fit:null}),true)
assert.equal(rpc("fitmatch_fit_evidence_v2",evidenceParams).input_version,raw.input_version)
const type=raw.classification.detailed_garment_type_code??raw.classification.garment_type_code
const intent={p_garment_type:type,p_fit:"regular",p_purpose:"thickInner"}
assert.equal(rpc("fitmatch_fit_intent_v2",intent),true)
const tailored=rpc("fitmatch_fit_evidence_v2",evidenceParams)
assert.equal(tailored.wear_purpose.value,"thickInner")
assert.equal(tailored.user_preference.scope,"garmentType")
assert.equal(tailored.user_preference.value,"regular")
assert.equal(rpc("fitmatch_fit_evidence_v2",evidenceParams,other).wear_purpose,undefined)
assert.throws(()=>rpc("fitmatch_fit_intent_v2",{...intent,p_garment_type:"unknownType"}))
assert.equal(rpc("fitmatch_fit_intent_v2",{...intent,p_fit:null,p_purpose:null}),true)
const item=raw.garments[0]
const area={p_item:item.id,p_revision:item.revision,p_area:"chest",p_comfort:"small"}
assert.equal(rpc("fitmatch_fit_area_v2",area,other),false)
assert.equal(rpc("fitmatch_fit_area_v2",area),true)
const observed=rpc("fitmatch_fit_evidence_v2",evidenceParams)
assert.equal(observed.garments[0].area_feedback.chest,"small")
assert.notEqual(observed.input_version,raw.input_version)
assert.equal(rpc("fitmatch_fit_area_v2",{...area,p_comfort:null}),true)
assert.equal(rpc("fitmatch_fit_evidence_v2",evidenceParams).input_version,raw.input_version)
function design(lines,key="E123456-000"){
  const detail={contract_version:"fitmatch-retailer-api-v1",source_product_key:"E123456",source_code:"uniqlo",
    details:{result:{productId:key,designDetail:lines}}}
  return sql("select fitmatch_vnext.fit_design_attributes_v2('uniqlo','E123456','"+JSON.stringify(detail)+"')")
}
assert.equal(design("- 핏: 슬림 핏<br>- 안감: 없음").fit.value,"slim")
assert.deepEqual(design("- 핏: 슬림 핏<br>- 핏: 레귤러 핏"),{})
assert.deepEqual(design("- 핏: 슬림 핏","E123456-001"),{})
assert.deepEqual(design("- 핏: 슬림 핏과 다른 핏"),{})
let handler, calls=0
Object.defineProperty(Deno,"serve",{value:serve=>{handler=serve}})
globalThis.fetch=async(input,init)=>{
  const req=new Request(input,init)
  const {origin,pathname}=new URL(req.url)
  if(origin===server && pathname==="/auth/v1/user"){
    assert.equal(req.headers.get("authorization"),"Bearer account")
    return Response.json({id:owner,is_anonymous:false,aud:"authenticated",app_metadata:{},user_metadata:{}})
  }
  if(origin===server && pathname.startsWith("/rest/v1/rpc/")){
    const name=pathname.split("/").at(-1)
    const privileged=name!=="fitmatch_fit_evidence_v2"
    assert.equal(req.headers.get("apikey"),privileged?adminKey:publicKey)
    assert.equal(req.headers.get("authorization"),"Bearer "+(privileged?adminKey:"account"))
    return Response.json(rpc(name,await req.json(),owner,privileged))
  }
  assert.equal(origin,"https://api.openai.com")
  const body=await req.json(), data=JSON.parse(body.messages[1].content)
  assert.equal(data.sizes.length,7)
  assert.equal(body.store,false)
  assert.equal(body.response_format.json_schema.strict,true)
  assert(!body.messages[1].content.includes(owner))
  calls++
  const choice=calls===1?"s2":"s5"
  const answer={schemaVersion:data.schemaVersion,contextKey:data.contextKey,verdict:"tryOn",
    primarySizeID:choice,alternativeSizeID:null,reasonRefs:[choice+".m1.g1"],riskRefs:[choice+".m2.g1"],
    uncertaintyCodes:["singleObservation"],conditionCode:null,alternativeCostRefs:[],alternativeBenefitRefs:[],
    missingEvidenceCodes:[],holdEvidenceBySize:[]}
  const schema=body.response_format.json_schema.schema.$defs
  const {schemaVersion,contextKey,verdict,conditionCode,primarySizeID,alternativeSizeID,
    uncertaintyCodes,holdEvidenceBySize,missingEvidenceCodes,reasonRefs,riskRefs,alternativeBenefitRefs,alternativeCostRefs}=answer
  function roles(field,positive,negative,yes,no) {
    return Object.fromEntries((field.anyOf?.[0]??field).required.map(k=>[k,positive[0]?.endsWith("."+k)?(yes==="reason"?"topReason":"topBenefit"):positive.some(ref=>ref.endsWith("."+k))?yes:
      negative.some(ref=>ref.endsWith("."+k))?no:"skip"]))
  }
  const primaryRoles=roles(schema.primaryRoles,reasonRefs,riskRefs,"reason","risk")
  const alternativeRoles=schema.pick?null:roles(schema.alternative.anyOf[1].properties.alternativeRoles,alternativeBenefitRefs,alternativeCostRefs,"benefit","cost")
  const alternative=alternativeSizeID?{alternativeSizeID,alternativeRoles}:null
  const judgment=verdict==="hold"?{verdict,holdEvidenceBySize}:verdict==="insufficientEvidence"?{verdict,missingEvidenceCodes}:
    {verdict,...(conditionCode===null?{}:{conditionCode}),primaryRoles,...(schema.pick?{
        pick:alternativeSizeID?primarySizeID+">"+alternativeSizeID+":"+alternativeBenefitRefs[0].split(".").slice(1).join(".")+":"+alternative.benefitGoal:primarySizeID,
        alternativeCosts:alternativeCostRefs.map(ref=>ref.split(".").slice(1).join("."))}
        :{primarySizeID,alternative})}
  const wire={schemaVersion,contextKey,judgment,uncertaintyCodes}
  return Response.json({model:body.model,choices:[{finish_reason:"stop",message:{content:JSON.stringify(wire)}}],
    usage:{prompt_tokens:100,completion_tokens:100,prompt_tokens_details:{cached_tokens:50}}})
}
await import("../../functions/fitmatch-advice/index.ts")
const request={action:"size_decision_v2",build:"7",productId:raw.product_id,variantId:raw.variant_id,
  requestId:raw.request_id,requestedGroup:"B",sizeIds:raw.sizes.map(s=>s.id),consent:false,checkOnly:true}
async function post(body){
  const response=await handler(new Request(server+"/functions/v1/fitmatch-advice",{method:"POST",
    headers:{"Authorization":"Bearer account"},body:JSON.stringify(body)}))
  const result=await response.json()
  assert.equal(response.status,200,JSON.stringify(result.error))
  return result
}
function history(user=owner){return rpc("fitmatch_fit_history_v2",{p_offset:0},user)}
function save(result){
  assert.equal(rpc("fitmatch_fit_save_v2",{p_request_id:result.requestId,p_input_version:result.inputVersion}),true)
}
const count=history().length
sql("update fitmatch_vnext.fit_budget_v2 set enabled=false")
assert.equal((await post(request)).failureCode,"disabled")
sql("update fitmatch_vnext.fit_budget_v2 set enabled=true,user_daily=50,monthly_calls=50,monthly_tokens=1000000")
sql("delete from fitmatch_vnext.fit_access_v2 where owner_id='"+owner+"'")
assert.equal(rpc("fitmatch_fit_allowed_v2",{p_owner:owner,p_model:"gpt-6-luna"},owner,true),false)
sql("insert into fitmatch_vnext.fit_access_v2(owner_id,model,expires_at,request_limit) values ('"+owner+"','"+(mode==="qa"?"gpt-6-luna":"gpt-5.4-mini")+"',now()+interval '1 hour',90000)")
assert.equal((await post(request)).state,"consentRequired")
assert.equal(calls,0)
assert.equal(history().length,count)
const consentId=rpc("fitmatch_fit_grant_v2")
const approved={...request,consent:true,consentId,checkOnly:false}
const first=await post(approved)
assert.equal(first.origin,"ai",first.failureCode)
assert.equal(sql("select to_jsonb(attempted and input_tokens=100 and cached_input=50 and response_model=requested_model) from fitmatch_vnext.fit_calls_v2 where trace_id='"+first.traceId+"'"),true)
assert.equal(first.decision.primarySizeID,raw.sizes[1].id)
assert(first.sizes[0].originalMeasurements.length)
save(first)
save(first)
for(let i=0;i<10;i++){
  assert.equal(history().length,count+1)
  assert.deepEqual(history()[0],first)
}
assert.equal(history(other).length,0)
assert.equal(calls,1)
const cached=await post({...approved,requestId:crypto.randomUUID()})
assert(cached.cacheHit)
assert.deepEqual(cached.decision,first.decision)
assert.equal(calls,1)
const fresh=await post({...approved,requestId:crypto.randomUUID(),reanalyze:true})
assert.equal(fresh.decision.primarySizeID,raw.sizes[4].id)
save(fresh)
assert.equal(calls,2)
assert.deepEqual(history()[0],fresh)
assert.deepEqual(history()[1],first)
assert(rpc("fitmatch_fit_revoke_v2"))
const denied=await post({...approved,requestId:crypto.randomUUID()})
assert.equal(denied.origin,"measurementsOnly")
assert.equal(denied.decision,null)
assert.equal(calls,2)
assert.deepEqual(history()[1],first)
console.log("PASS",mode,"HTTP + PostgreSQL, mock AI calls",calls)
