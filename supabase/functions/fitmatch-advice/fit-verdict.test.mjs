import test from "node:test"
import assert from "node:assert/strict"
import { decisionSchema, decodeDecision, modelRequest, fitVersion, parseRequest, binding } from "./fit-verdict.mjs"
import { validateSizeDecision } from "./size-decision.mjs"

export function coat() {
  const sizes = []
  const facts = Object.create(null)
  const codes = ["chest_width", "shoulder_width", "back_length"]
  const owned = [75,53,76]
  const labels = ["S","M","L","XL","XXL","3XL","4XL"]
  const values = [[60,55,64.5],[63,56.5,66.5],[66,58,68.5],[70,60,71.5],[74,62,72.5],[78,64,73.5],[82,66,74.5]]
  const modelInput = { sizes:[], uncertaintyCodes:["singleObservation","unknownShoulderStructure"],
    missingEvidenceCodes:["structure"], allowedConditionCodes:["moreRoom","closerFit"], policy:{id:"outer"} }
  for (const [i,row] of values.entries()) {
    const candidateKey = "s"+(i+1)
    const id = "aaaa0000-0000-4000-b000-00000000000"+i
    const measurements = row.map((target,j) => {
      const metric = {code:codes[j],basis:codes[j],unit:"cm",target,center:owned[j],
        delta:target-owned[j],count:1,good:1,lo:owned[j],hi:owned[j]}
      facts[candidateKey+"."+codes[j]] = {...metric,candidateKey,sizeID:id,cohortKey:"good"}
      return metric
    })
    sizes.push({id,label:labels[i],stock:"available",measurements})
    modelInput.sizes.push({key:candidateKey, measurements})
  }
  return {policyVersion:"policy-test",status:"ready",modelInput,sizes,facts}
}
export function verdict(overrides = {}) {
  return {schemaVersion:fitVersion, contextKey:"test",verdict:"tryOn",primarySizeID:"s5",alternativeSizeID:"s6",
    reasonRefs:["s5.chest_width"],riskRefs:["s5.shoulder_width","s5.back_length"],conditionCode:null,
    alternativeBenefitRefs:["s6.chest_width"],alternativeCostRefs:["s6.shoulder_width"],
    uncertaintyCodes:["singleObservation","unknownShoulderStructure"],holdEvidenceBySize:[],
    missingEvidenceCodes:[],...overrides}
}
const noAlt = {alternativeSizeID:null,alternativeBenefitRefs:[],alternativeCostRefs:[]}
const noChoice = {...noAlt,primarySizeID:null,reasonRefs:[],riskRefs:[]}
test("v1 reproduced 12-size/8-axis limits; v2 request can carry more than 12 verified IDs",()=>{
  assert.throws(()=>validateSizeDecision({action:"size_decision_v1",consent:true,group:"B",
    options:Array(13).fill({count:1,good:0,axes:[{code:"chest_width",delta:-1,near:1,step:1,weight:1}]})}))
  const ids = Array.from({length:21},()=>crypto.randomUUID())
  const input = {action:"size_decision_v2",requestId:crypto.randomUUID(),productId:crypto.randomUUID(),
    variantId:crypto.randomUUID(),consent:true,consentId:crypto.randomUUID(),sizeIds:ids}
  assert.deepEqual(parseRequest(input).sizeIds,ids)
  for (const edit of [{sizeIds:[ids[0],ids[0]]},{consent:"yes"},{model:"own"},{profile:{}},{ownerId:ids[1]},{requestedGroup:"X"}])
    assert.throws(()=>parseRequest({...input,...edit}))
})
test("seamless down: all 7 rows, other valid choice wins, honest comparison bases, no artificial XL",()=>{
  const e=coat()
  assert.deepEqual(e.sizes.slice(3,6).map(s=>s.measurements.map(m=>m.delta)),[[-5,7,-4.5],[-1,9,-3.5],[3,11,-2.5]])
  const request=modelRequest(e,"test","gpt-5.4-mini")
  assert.equal(JSON.parse(request.messages[1].content).sizes.length,7)
  assert.equal(request.response_format.json_schema.strict,true)
  assert.equal(request.store,false)
  const first=decodeDecision(e,verdict(),"test")
  assert.equal(first.decision.primarySizeID,e.sizes[4].id)
  assert.equal(first.decision.alternativeSizeID,e.sizes[5].id)
  assert.equal(first.decision.verdict,"tryOn")
  assert.deepEqual(first.facts.filter(f=>f.comparisonSizeId).map(f=>f.delta),[4,2])
  assert.equal(first.facts.find(f=>f.ref==="s6.shoulder_width").delta,11)
  const second=decodeDecision(e,verdict({verdict:"conditional",conditionCode:"moreRoom",primarySizeID:"s6",
    alternativeSizeID:"s5",reasonRefs:["s6.chest_width"],riskRefs:["s6.shoulder_width"],
    alternativeBenefitRefs:["s5.shoulder_width"],alternativeCostRefs:["s5.chest_width"]}),"test")
  assert.equal(second.decision.primarySizeID,e.sizes[5].id)
  assert.equal(second.decision.alternativeSizeID,e.sizes[4].id)
  assert.equal(decodeDecision(e,verdict(noAlt),"test").decision.verdict,"tryOn")
  assert.equal(decodeDecision(e,verdict({...noAlt,verdict:"recommend",primarySizeID:"s1",reasonRefs:["s1.chest_width"],riskRefs:[]}),"test").decision.primarySizeID,e.sizes[0].id)
})
test("hold must cover each in-stock or unconfirmed option, insufficientEvidence needs missing facts",()=>{
  const e=coat()
  e.sizes[0].stock="soldOut"
  e.sizes[1].stock="unknown"
  const parts=e.sizes.slice(1).map((_,i)=>({sizeID:"s"+(i+2),refs:["s"+(i+2)+".chest_width"]}))
  const hold=verdict({...noChoice,verdict:"hold",holdEvidenceBySize:parts})
  assert.equal(decodeDecision(e,hold,"test").decision.holdEvidenceBySize.length,6)
  for (const rows of [[],parts.slice(1),[...parts.slice(1),parts[2]]])
    assert.throws(()=>decodeDecision(e,{...hold,holdEvidenceBySize:rows},"test"))
  const insufficient=verdict({...noChoice,verdict:"insufficientEvidence",missingEvidenceCodes:["structure"]})
  assert.equal(decodeDecision(e,insufficient,"test").decision.primarySizeID,null)
  assert.throws(()=>decodeDecision(e,{...insufficient,missingEvidenceCodes:[]},"test"))
})
test("no rewriting malformed, stale, unavailable, contradictory or unsupported judgments",()=>{
  const e=coat()
  for(const bad of [{contextKey:"other"},{schemaVersion:"other"},{primarySizeID:"s0"},{alternativeSizeID:"s5"},
    {reasonRefs:["s1.back_length"]},{riskRefs:["s5.shoulder_width.narrower"]},{conditionCode:"other"},
    {reasonRefs:[]},{unknown:"certainty"},{verdict:"conditional"},{verdict:"hold"},{uncertaintyCodes:["unknownStretch"]},
    {riskRefs:[],uncertaintyCodes:[]},{alternativeCostRefs:["s6.chest_width"]},{alternativeBenefitRefs:[]},
    {reasonRefs:["s5.back_length"]},{holdEvidenceBySize:[{sizeID:"s5",refs:[]}]}])
    assert.throws(()=>decodeDecision(e,verdict(bad),"test"),JSON.stringify(bad))
  for (const stock of ["soldOut","stopped"]) {
    e.sizes[4].stock=stock
    assert.throws(()=>decodeDecision(e,verdict(),"test"))
  }
  e.sizes[4].stock="unknown"
  e.facts["s5.shoulder_width"].delta=-9
  assert.throws(()=>decodeDecision(e,verdict(),"test"))
  e.facts["s5.shoulder_width"].delta=9
  e.facts["s5.shoulder_width"].unit="in"
  assert.throws(()=>decodeDecision(e,verdict(),"test"))
})
test("context binds all material revisions but no name, URL, internal identity or secret in model payload", async()=>{
  const e=coat()
  const x=["a","p","v","snapshot","model","epoch"]
  const key=await binding(e,...x)
  for(const i of x.keys())assert.notEqual(key,await binding(e,...x.with(i,"different")))
  assert.notEqual(key,await binding({...e,policyVersion:"new"},...x))
  const body=modelRequest(e,key,"gpt-5.4-mini")
  assert(!JSON.stringify(body).includes(e.sizes[0].id))
  assert.deepEqual(Object.keys(decisionSchema.properties).sort(),Object.keys(verdict()).sort())
  for (const unsafe of ["https://private","name@example.com",crypto.randomUUID()]) {
    assert.throws(()=>modelRequest({...e,modelInput:{...e.modelInput,unsafe}},key,"gpt-5.4-mini"))
  }
})

test("category axis guide preserves every cohort and gives no preselected verdict or benefit",()=>{
  const e=coat()
  e.modelInput.policy={primary:[["waist_width","waist_circumference"],["hip_width"]],secondary:[["hem_width"]]}
  e.modelInput.metricDefinitions={m1:["hem_width"],m2:["waist_width"],m3:["hip_width"]}
  e.modelInput.userPreference="over"
  e.facts={"s1.m1.g1":{},"s1.m2.g1":{},"s1.m2.g2":{},"s2.m3.g2":{}}
  const {messages,response_format}=modelRequest(e,"test","gpt-6-luna")
  const arms=response_format.json_schema.schema.$defs.primaryRoles.anyOf
  assert.deepEqual(arms.map(arm=>arm.required[0]),["m2.g1","m2.g2","m3.g2","m1.g1"])
  assert.ok(arms.every(arm=>arm.required.length===4))
  const data=JSON.parse(messages[1].content)
  assert.deepEqual(data.axisGuide,{"m1.g1":["hem_width","secondary"],"m2.g1":["waist_width","primary"],
    "m2.g2":["waist_width","primary"],"m3.g2":["hip_width","primary"]})
  assert.equal(data.userPreference,"over")
  assert.deepEqual(data.sizes,e.modelInput.sizes)
  assert.equal(data.verdict,undefined)
  assert.equal(data.primarySizeID,undefined)
})

test("a coat and a blouson keep their own length context without removing either comparison",()=>{
  const e=coat()
  Object.assign(e.modelInput,{
    policy:{primary:[["chest_width"],["back_length"]],secondary:[]},
    metricDefinitions:{m1:["back_length"],m2:["chest_width"]},
    closet:{cohorts:[["g1","coat","UNISEX","regular","good"],["g2","blouson","UNISEX","regular","large"]]}
  })
  e.facts={"s1.m1.g1":{},"s1.m1.g2":{},"s1.m2.g2":{}}
  const {messages,response_format}=modelRequest(e,"test","gpt-6-luna")
  const guide=JSON.parse(messages[1].content).axisGuide
  assert.deepEqual(guide["m1.g1"],["back_length","primary","coat","good"])
  assert.deepEqual(guide["m1.g2"],["back_length","primary","blouson","large"])
  const arms=response_format.json_schema.schema.$defs.primaryRoles.anyOf
  assert.deepEqual(arms.map(arm=>arm.required[0]),["m2.g2","m1.g1","m1.g2"])
})

test("one role per cohort axis, no mixed candidate references or orphan alternatives",async()=>{
  const {expandModelDecision}=await import("./fit-verdict.mjs")
  const e=coat()
  const schema=modelRequest(e,"test","gpt-6-luna").response_format.json_schema.schema
  const {reasonRefs,riskRefs,alternativeBenefitRefs,alternativeCostRefs,...fields}=verdict()
  const primaryRoles={chest_width:"topReason",shoulder_width:"risk",back_length:"risk"}
  const alternativeRoles={chest_width:"topBenefit",shoulder_width:"cost",back_length:"skip"}
  const {schemaVersion,contextKey,verdict:action,primarySizeID,alternativeSizeID,conditionCode,uncertaintyCodes}=fields
  const judgment={verdict:action,primarySizeID,primaryRoles,alternative:{alternativeSizeID,alternativeRoles}}
  const wire={schemaVersion,contextKey,judgment,uncertaintyCodes}
  assert.deepEqual(expandModelDecision(wire,schema),verdict())
  for(const patch of [{primaryFocus:"shoulder_width"},{primaryFocus:"invented"},{conditionCode:"moreRoom"},{verdict:"conditional"},{alternativeSizeID:null},{primaryRoles:{...primaryRoles,extra:"risk"}},
    {primaryRoles:{...primaryRoles,chest_width:["reason","risk"]}},{alternativeRoles:{chest_width:"benefit"}}]){
    assert.throws(()=>expandModelDecision({...wire,judgment:{...judgment,...patch}},schema))
  }
  const ordered=expandModelDecision({...wire,judgment:{...judgment,primaryRoles:{
    chest_width:"reason",shoulder_width:"risk",back_length:"topReason"}}},schema)
  assert.deepEqual(ordered.reasonRefs,["s5.back_length","s5.chest_width"])
  assert.deepEqual(ordered.riskRefs,["s5.shoulder_width"])
  const switched=expandModelDecision({...wire,judgment:{...judgment,primarySizeID:"s4"}},schema)
  assert.equal(decodeDecision(e,switched,"test").decision.primarySizeID,e.sizes[3].id)
})
