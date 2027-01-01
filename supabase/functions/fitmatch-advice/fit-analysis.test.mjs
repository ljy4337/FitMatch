import test from "node:test"
import {readFileSync} from "node:fs"
import assert from "node:assert/strict"
import { fixtureID, fixtureMeasurement, seamlessDownSnapshot } from "./fit-evidence.fixture.mjs"
import { garmentPolicies } from "./fit-evidence.mjs"
import { analyzeFit } from "./fit-analysis.mjs"

const snapshot=seamlessDownSnapshot()
const request={action:"size_decision_v2",requestId:snapshot.request_id,productId:snapshot.product_id,
  variantId:snapshot.variant_id,consent:true,consentId:fixtureID(21),sizeIds:snapshot.sizes.map(s=>s.id)}
function harness(overrides={}) {
  const events=[], staged=[], calls=[], saved=new Map(), cache=new Map(), active=new Map()
  const storage={
    async enabled(){return true},
    async read(req){return {...structuredClone(snapshot),request_id:req.requestId}},
    async claim({work,trace,fresh}) {
      if(active.has(work))return {kind:"pending"}
      if(!fresh&&cache.has(work))return {kind:"cached",...cache.get(work)}
      active.set(work,trace)
      return {kind:"granted"}
    },
    async finish({trace,result}) {
      for(const [k,v] of active)if(v===trace){active.delete(k);if(result)cache.set(k,{trace,value:result})}
      return true
    },
    async stage(value) {staged.push(value); if(!saved.has(value.requestId))saved.set(value.requestId,value);return saved.get(value.requestId)},
    ...overrides.storage,
  }
  const run=(edit={},options={})=>analyzeFit({...request,...edit},{
    owner:snapshot.owner_id,storage,enabled:true,config:{provider:"openai",key:"unit",model:"gpt-5.4-mini",
      url:"https://api.openai.com/v1/chat/completions"},log:v=>events.push(v),
    async transport(url,{body}) {
      const input=JSON.parse(JSON.parse(body).messages[1].content)
      calls.push(input)
      const result={schemaVersion:"fit_decision_v2",contextKey:input.contextKey,verdict:"tryOn",
        primarySizeID:"s5",alternativeSizeID:"s6",reasonRefs:["s5.m1.g1"],riskRefs:["s5.m2.g1"],
        conditionCode:null,alternativeBenefitRefs:["s6.m1.g1"],alternativeCostRefs:["s6.m2.g1"],
        uncertaintyCodes:["singleObservation"],holdEvidenceBySize:[],missingEvidenceCodes:[],...overrides.result}
      const schema=JSON.parse(body).response_format.json_schema.schema.$defs
      const {schemaVersion,contextKey,verdict,conditionCode,primarySizeID,alternativeSizeID,
        uncertaintyCodes,holdEvidenceBySize,missingEvidenceCodes,reasonRefs,riskRefs,alternativeBenefitRefs,alternativeCostRefs}=result
      function roles(field,positive,negative,yes,no) {
        return Object.fromEntries((field.anyOf?.[0]??field).required.map(k=>[k,positive[0]?.endsWith("."+k)?(yes==="reason"?"topReason":"topBenefit"):positive.some(ref=>ref.endsWith("."+k))?yes:
          negative.some(ref=>ref.endsWith("."+k))?no:"skip"]))
      }
      const primaryRoles=roles(schema.primaryRoles,reasonRefs,riskRefs,"reason","risk")
      const alternativeRoles=schema.pick?null:roles(schema.alternative.anyOf[1].properties.alternativeRoles,alternativeBenefitRefs,alternativeCostRefs,"benefit","cost")
      const alternative=alternativeSizeID?{alternativeSizeID,benefitGoal:alternativeSizeID==="s6"?"moreSpace":"closerToGood",alternativeRoles}:null
      const judgment=verdict==="hold"?{verdict,holdEvidenceBySize:Object.fromEntries(
        holdEvidenceBySize.map(({sizeID,refs})=>[sizeID,refs.map(ref=>ref.slice(sizeID.length+1))]))}:verdict==="insufficientEvidence"?{verdict,knownMetric:"m1",missingEvidenceCodes}:
        {verdict,...(conditionCode===null?{}:{conditionCode}),primaryRoles,...(schema.pick?{
        pick:alternativeSizeID?primarySizeID+">"+alternativeSizeID+":"+alternativeBenefitRefs[0].split(".").slice(1).join(".")+":"+alternative.benefitGoal:primarySizeID,
        alternativeCosts:alternativeCostRefs.map(ref=>ref.split(".").slice(1).join("."))}
        :{primarySizeID,alternative})}
      const wire={schemaVersion,contextKey,judgment,uncertaintyCodes}
      return Response.json({choices:[{finish_reason:"stop",message:{content:JSON.stringify(wire)}}],
        usage:{prompt_tokens:900,completion_tokens:99}})
    },...options})
  return {run,events,staged,calls,saved,cache}
}
test("one authenticated analysis, frozen result and original variant, ten reads, no second call",async()=>{
  const h=harness()
  const first=await h.run()
  assert.equal(first.origin,"ai")
  assert.equal(first.decision.primarySizeID,fixtureID(14))
  assert.equal(first.decision.alternativeSizeID,fixtureID(15))
  assert.equal(h.calls[0].sizes.length,7)
  assert.equal(h.saved.size,1)
  for(let i=0;i<10;i++)assert.deepEqual(JSON.parse(JSON.stringify(h.saved.get(first.requestId))),JSON.parse(JSON.stringify(first)))
  assert.equal(h.calls.length,1)
  assert.equal(h.events[0].inputTokens,900)
  assert(!JSON.stringify(h.events).includes(snapshot.product_name))
  assert(!JSON.stringify(h.events).includes(snapshot.owner_id))
  assert(!JSON.stringify(h.calls).includes(snapshot.source_url))
  assert.deepEqual((await h.run()).decision,first.decision)
  assert.equal(h.saved.size,1)
  assert.equal(h.calls.length,1)
})
test("disable, no consent, sold out, limits, invalid response, HTTP and timeout yield facts alone",async()=>{
  for(const [reason,init,edit,options] of [
    ["disabled",{},{},{enabled:false}],["consentRequired",{},{consent:false,consentId:null},{}],
    ["quota",{storage:{claim:async()=>({kind:"quota"})}},{},{}],
    ["soldOut",{storage:{read:async()=>({...snapshot,sizes:snapshot.sizes.map(s=>({...s,stock:"stopped"}))})}},{},{}],
    ["invalidResponse",{result:{primarySizeID:"s19"}},{},{}],
    ["invalidResponse",{},{},{transport:async()=>new Response("garbage")}],
    ["quota",{},{},{transport:async()=>new Response("",{status:429})}],
    ["provider",{},{},{transport:async()=>new Response("",{status:503})}],
    ["timeout",{},{},{transport:async()=>{throw new DOMException("","TimeoutError")}}],
  ]){
    const h=harness(init)
    const got=await h.run(edit,options)
    assert.equal(got.failureCode,reason)
    assert.equal(got.origin,"measurementsOnly")
    assert.equal(got.decision,null)
    assert.equal(got.sizes[4].measurements.length,3)
    assert.equal(h.cache.size,0)
    if(["disabled","consentRequired","soldOut","quota"].includes(reason))assert.equal(h.calls.length,0)
  }
})
test("owner, variant, actual options and revision are enforced, cancellation never publishes",async()=>{
  for(const edit of [{owner_id:fixtureID(90)},{variant_id:fixtureID(90)},{sizes:snapshot.sizes.slice(1)}]){
    const h=harness({storage:{read:async()=>({...snapshot,...edit})}})
    await assert.rejects(h.run(),/stale/)
    assert.equal(h.calls.length,0)
    assert.equal(h.staged.length,0)
  }
  let n=0
  const changed=harness({storage:{read:async()=>n++?{...snapshot,input_version:"7".repeat(64)}:snapshot}})
  await assert.rejects(changed.run(),/stale/)
  assert.equal(changed.staged.length,0)
  const stopped=harness()
  await assert.rejects(stopped.run({},{signal:AbortSignal.abort()}))
  assert.equal(stopped.calls.length,0)
  assert.equal(stopped.staged.length,0)
})

test("consent preflight has one ID, no staging and no model call; kill switch suppresses prompt",async()=>{
  const h=harness()
  const probe={checkOnly:true,consent:false,consentId:null}
  assert.equal((await h.run(probe)).state,"consentRequired")
  assert.equal((await h.run(probe,{enabled:false})).failureCode,"disabled")
  assert.equal((await harness({storage:{enabled:async()=>false}}).run(probe)).failureCode,"disabled")
  await assert.rejects(h.run({checkOnly:true}),/invalid_request/)
  assert.equal(h.staged.length,0)
  assert.equal(h.calls.length,0)
  const approved=await h.run()
  assert.equal(approved.requestId,request.requestId)
  assert.equal(h.staged.length,1)
  assert.equal(h.calls.length,1)
})
test("same conditions reuse only validated work; reanalysis binds its own provider attempt",async()=>{
  const edit={}
  const h=harness({result:edit})
  const original=await h.run()
  assert.equal((await h.run({requestId:fixtureID(35)})).cacheHit,true)
  assert.equal(h.calls.length,1)
  Object.assign(edit,{verdict:"conditional",conditionCode:"moreRoom",primarySizeID:"s6",alternativeSizeID:"s5",
    reasonRefs:["s6.m1.g1"],riskRefs:["s6.m2.g1"],alternativeBenefitRefs:["s5.m2.g1"],alternativeCostRefs:["s5.m1.g1"]})
  const fresh=await h.run({requestId:fixtureID(36),reanalyze:true})
  assert.equal(fresh.decision.primarySizeID,fixtureID(15))
  assert.equal(fresh.decision.alternativeSizeID,fixtureID(14))
  assert.equal(h.saved.get(original.requestId).decision.primarySizeID,fixtureID(14))
  assert.notEqual(h.calls[1].contextKey,h.calls[0].contextKey)
  edit.contextKey=h.calls[1].contextKey
  const stale=await h.run({requestId:fixtureID(37),reanalyze:true})
  assert.equal(stale.failureCode,"invalidResponse")
  assert.equal(stale.decision,null)
})
test("merged concurrent requests share a single model invocation",async()=>{
  const h=harness()
  const results=await Promise.all([h.run(),h.run({requestId:fixtureID(38)})])
  assert.equal(h.calls.length,1)
  assert.equal(h.saved.size,2)
  assert.deepEqual(results[0].decision,results[1].decision)
  assert.notEqual(results[0].requestId,results[1].requestId)
  assert.equal(results.filter(r=>r.cacheHit).length,1)
})
test("ties, one extreme outlier, prior wear feedback, incomplete axes and no previous selection reach model",async()=>{
  for(const comfort of ["small","large","good","unrated"]){
    const raw=structuredClone(snapshot)
    raw.garments[0].comfort=comfort
    raw.sizes[0].normalized_measurements[0].value=8
    raw.sizes[1].normalized_measurements=structuredClone(raw.sizes[0].normalized_measurements)
    raw.sizes[2].normalized_measurements.pop()
    raw.sizes[3].normalized_measurements=[]
    raw.sizes[3].original_measurements.push({key:"body",label:"권장 신체 치수",value:87,unit:"cm",uncomparable_reason:"bodyChart"})
    const h=harness({storage:{read:async()=>raw}})
    const got=await h.run()
    assert.equal(got.origin,"ai")
    assert.equal(h.calls.length,1)
    assert.equal(h.calls[0].sizes.length,7)
    assert.equal(got.sizes[3].measurements.length,0)
    assert.equal(got.sizes[3].originalMeasurements.at(-1).uncomparableReason,"bodyChart")
    assert(!JSON.stringify(h.calls[0]).includes("권장 신체 치수"))
    assert.equal(got.decision.primarySizeID,fixtureID(14))
  }
})
test("partial bundle evidence cannot support a whole bundle choice; AI may report missing components",async()=>{
  const read=async()=>({...snapshot,applicability:"limitedComponents"})
  const unsupported=await harness({storage:{read}}).run()
  assert.equal(unsupported.decision,null)
  const approved=await harness({storage:{read},result:{verdict:"insufficientEvidence",primarySizeID:null,
    alternativeSizeID:null,reasonRefs:[],riskRefs:[],alternativeBenefitRefs:[],alternativeCostRefs:[],
    missingEvidenceCodes:["coverage"]}}).run()
  assert.equal(approved.decision.verdict,"insufficientEvidence")
})
test("waist narrower than a small pair in every row: complete hold survives storage; incomplete hold fails closed",async()=>{
  const {fixtureMeasurement}=await import("./fit-evidence.fixture.mjs")
  const raw=structuredClone(snapshot)
  raw.classification={category_code:"bottoms",garment_type_code:"jeans",audience_code:"UNISEX"}
  raw.group_code="C"
  raw.garments[0]={...raw.garments[0],subtype:"jeans",category:"bottoms",comfort:"small",
    normalized_measurements:[fixtureMeasurement("waist",45)]}
  for(const [index,row] of raw.sizes.entries()){
    row.normalized_measurements=[fixtureMeasurement("waist",34+index)]
    row.original_measurements=[]
  }
  const hold={verdict:"hold",primarySizeID:null,alternativeSizeID:null,reasonRefs:[],riskRefs:[],
    alternativeBenefitRefs:[],alternativeCostRefs:[],uncertaintyCodes:[],
    holdEvidenceBySize:raw.sizes.map((_,i)=>({sizeID:"s"+(i+1),refs:["s"+(i+1)+".m1.g1"]}))}
  for(const complete of [true,false]){
    if(!complete)hold.holdEvidenceBySize.pop()
    const h=harness({storage:{read:async()=>raw},result:hold})
    const result=await h.run()
    assert.equal(h.calls.length,1)
    assert.equal(h.saved.size,1)
    assert(result.facts.every(f=>f.delta<0))
    assert.equal(h.saved.get(result.requestId).decision?.verdict,complete?"hold":undefined)
    assert.equal(result.origin,complete?"ai":"measurementsOnly")
    assert(!result.decision?.primarySizeID && !result.decision?.alternativeSizeID)
  }
})

test("the iOS test bundle contains the exact Edge snapshot apart from clock and random trace",async()=>{
  const response=await harness().run()
  const fixture=new URL("../../../FitMatchTests/FitDecisionWire.json",import.meta.url)
  const frozen=JSON.parse(readFileSync(fixture,"utf8"))
  assert.deepEqual(JSON.parse(JSON.stringify({...response,traceId:frozen.traceId,createdAt:frozen.createdAt})),frozen)
})

test("each active category reaches one model call with its own garment axes and no prior choice", async()=>{
  const inventory=JSON.parse(readFileSync(new URL("../../../Docs/QA/FitMatch_FitEvidenceInventory.json",import.meta.url),"utf8"))
  const groups={tops:"A",outerwear:"B",bottoms:"C",leggings:"C",skirts:"D",dresses:"E",underwear:"F",homewear:"G"}
  const checked=new Set()
  for(const {category,codes} of inventory.activeCategories)for(const {id} of codes){
    const raw=seamlessDownSnapshot()
    const bottoms=["bottoms","leggings","skirts"].includes(category) ||
      ["men_briefs","men_trunks","women_panty","homewear_bottom"].includes(id)
    const axes=bottoms?["waist","hip","outseam"]:category==="dresses"?["chest","waist","hip","back"]:["chest","back"]
    const row=i=>axes.map((axis,j)=>fixtureMeasurement(axis,40+j*12+i))
    raw.product_name="비교 검증용 의류"
    raw.group_code=groups[category]
    raw.classification={category_code:category,garment_type_code:id,product_structure_code:"SINGLE"}
    Object.assign(raw.garments[0],{subtype:id,category,normalized_measurements:row(4)})
    raw.sizes.forEach((s,i)=>{
      s.normalized_measurements=row(i)
      s.original_measurements=row(i).map(m=>({key:m.code,value:m.value,unit:m.unit}))
    })
    const h=harness({storage:{read:async()=>raw},result:{
      alternativeSizeID:null,alternativeBenefitRefs:[],alternativeCostRefs:[],riskRefs:[],
    }})
    const result=await h.run()
    assert.equal(h.calls.length,1,id)
    assert.equal(h.calls[0].policy.id,garmentPolicies[id],id)
    assert.equal(h.calls[0].product.comparisonGroup,groups[category],id)
    assert.equal(h.calls[0].sizes.length,raw.sizes.length,id)
    assert.equal(result.origin,"ai",id)
    assert.equal(h.saved.get(raw.request_id).decision.primarySizeID,raw.sizes[4].id,id)
    checked.add(id)
  }
  assert.equal(checked.size,54)
})

test("a changed stock snapshot while waiting must never publish a substituted choice",async()=>{
  const revised=structuredClone(snapshot)
  revised.input_version="c".repeat(64)
  revised.sizes[4].stock="soldOut"
  let first=true
  const h=harness({storage:{read:async()=>{if(first){first=false;return snapshot}return revised}}})
  await assert.rejects(h.run(),/stale/)
  assert.equal(h.calls.length,1)
  assert.equal(h.saved.size,0)
  assert.equal(h.staged.length,0)
})

test("the model never sees a source option selector but reanalysis retains its exact value",async()=>{
  const h=harness({storage:{read:async()=>({...snapshot,variant_key:"092241738211"})}})
  const first=await h.run()
  assert.equal(first.sourceVariantKey,"092241738211")
  assert.equal(h.saved.get(first.requestId).sourceVariantKey,first.sourceVariantKey)
  assert(!JSON.stringify(h.calls[0]).includes(first.sourceVariantKey))
})
