// Standalone provider acceptance probe. No account, device, database, retailer
// URL or user file is read. Live mode requires the explicit QA configuration.
// The real Edge orchestration is used, with synthetic storage in both modes.
import assert from "node:assert/strict"
import { configuration, isQAProject } from "../../supabase/functions/fitmatch-advice/core.mjs"
import { analyzeFit } from "../../supabase/functions/fitmatch-advice/fit-analysis.mjs"
import { fixtureID, fixtureMeasurement, seamlessDownSnapshot } from "../../supabase/functions/fitmatch-advice/fit-evidence.fixture.mjs"

const mode=process.argv[2]??"--mock"
assert(["--mock","--live"].includes(mode) && process.argv.length<=3)
const live=mode==="--live"
function settings(){
  if(!live)return {provider:"openai",model:"mock",url:"https://api.openai.com/v1/chat/completions",key:"fixture"}
  if(isQAProject(process.env.SUPABASE_URL)){
    try {
      const config=configuration(key=>process.env[key],"size_decision_v2")
      if(config.provider==="openai")return config
    } catch { /* Never print an invalid credential or raw configuration. */ }
  }
  console.error("BLOCKED · Dedicated QA origin and OpenAI configuration required. Calls 0.")
  process.exit(2)
}
const config=settings()
const cases=[
  ["A","tops","shirt_blouse","셔츠",["chest","shoulder","back","sleeve"],[55,48,71,62]],
  ["B","outerwear","puffer_jacket","심리스 다운 재킷"],
  ["C","bottoms","slacks_trousers","바지",["waist","hip","outseam"],[41,53,101]],
  ["E","dresses","dress","원피스",["chest","waist","hip","back"],[48,40,52,112]],
]
let calls=0
for(const [index,[group,category,garment,name,axes,owned]] of cases.entries()){
  const raw=seamlessDownSnapshot()
  raw.request_id=crypto.randomUUID()
  raw.product_id=fixtureID(index+71)
  raw.variant_id=fixtureID(index+81)
  raw.product_name=name
  raw.group_code=group
  raw.input_version=String(index+1).repeat(64)
  raw.classification={category_code:category,garment_type_code:garment,product_structure_code:"SINGLE"}
  Object.assign(raw.garments[0],{category,subtype:garment})
  if(axes){
    const rows=step=>axes.map((axis,j)=>fixtureMeasurement(axis,owned[j]+step*(j===0?2:1)))
    raw.garments[0].size="M"
    raw.garments[0].normalized_measurements=rows(0)
    raw.sizes=raw.sizes.slice(0,4).map((size,i)=>{
      const measurements=rows(i-1)
      return {...size,stock:"unknown",normalized_measurements:measurements,
        original_measurements:measurements.map(m=>({key:m.code,value:m.value,unit:m.unit}))}
    })
  }
  const request={action:"size_decision_v2",requestId:raw.request_id,productId:raw.product_id,
    variantId:raw.variant_id,consent:true,consentId:fixtureID(99),sizeIds:raw.sizes.map(s=>s.id)}
  let trace,stored,metrics
  const result=await analyzeFit(request,{
    owner:raw.owner_id,enabled:true,config,log:event=>{metrics=event},
    storage:{
      read:async()=>raw,claim:async input=>{trace=input.trace;return {kind:"granted"}},
      finish:async input=>input.trace===trace,
      stage:async value=>(stored=JSON.parse(JSON.stringify(value))),
    },
    async transport(url,request){
      assert.equal(url,"https://api.openai.com/v1/chat/completions")
      const data=JSON.parse(JSON.parse(request.body).messages[1].content)
      assert.equal(data.sizes.length,raw.sizes.length)
      assert.equal(data.product.comparisonGroup,group)
      assert.equal(++calls,index+1)
      if(live)return fetch(url,request)
      const pick=data.sizes[1]
      const key=pick.measurements[0][2][0][0]
      const lead=key.slice(key.indexOf(".")+1)
      const primaryRoles=Object.fromEntries(Object.keys(data.axisGuide)
        .map(axis=>[axis,axis===lead?"topReason":"skip"]))
      const choices=JSON.parse(request.body).response_format.json_schema.schema.$defs.pick
      if(choices)assert(choices.enum.includes(pick.key))
      const answer={schemaVersion:data.schemaVersion,contextKey:data.contextKey,
        judgment:{verdict:"tryOn",primaryRoles,...(choices?{pick:pick.key,alternativeCosts:[]}:
          {primarySizeID:pick.key,alternative:null})},
        uncertaintyCodes:["singleObservation"]}
      return Response.json({choices:[{finish_reason:"stop",message:{content:JSON.stringify(answer)}}]})
    },
  })
  const status={provider:live?"QA OpenAI":"MOCK",category,trace,model:config.model,count:metrics.count,
    elapsedMs:metrics.elapsedMs,usage:[metrics.inputTokens,metrics.outputTokens],http:metrics.http}
  if(!metrics.attempted || !metrics.validated || result.origin!=="ai"){
    console.error(JSON.stringify({...status,reason:result.failureCode??"no verified response"}))
    process.exit(1)
  }
  assert.equal(result.traceId,trace)
  assert.deepEqual(stored.decision,result.decision)
  const label=id=>result.sizes.find(s=>s.id===id)?.label??null
  const d=result.decision
  const refs=[...d.reasonRefs,...d.riskRefs,...d.alternativeBenefitRefs,...d.alternativeCostRefs,
    ...d.holdEvidenceBySize.flatMap(h=>h.refs)]
  const evidence=refs.map(key=>{
    const f=stored.facts.find(f=>f.ref===key)
    assert(f && Math.abs(f.delta-(f.target-f.center))<1e-7)
    return [key,label(f.sizeId),label(f.comparisonSizeId)??"closet",f.code,f.delta]
  })
  console.log(JSON.stringify({...status,verdict:d.verdict,primary:label(d.primarySizeID),
    alternative:label(d.alternativeSizeID),condition:d.conditionCode,missing:d.missingEvidenceCodes,
    uncertainty:d.uncertaintyCodes,evidence}))
}
assert.equal(calls,4)
console.log(live?"PASS · 4 real responses, local storage only. Review garment evidence separately.":"PASS · 4 simulated responses. Real calls 0.")
