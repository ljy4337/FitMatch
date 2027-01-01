import test from 'node:test'
import assert from 'node:assert/strict'
import { gunzipSync } from 'node:zlib'
import { readFileSync } from 'node:fs'
import { buildFitEvidence } from './fit-evidence.mjs'
import { modelRequest,decodeDecision } from './fit-verdict.mjs'
import { benefitMatches,areaFeedback } from './fit-wear.mjs'
import { seamlessDownSnapshot } from './fit-evidence.fixture.mjs'

// Six preserved QA wardrobe projections. Test facts and model inputs, never
// prescribe the answer to a paid model. Units and basis come from the chart.
const source=new URL('../../../Docs/QA/FitMatch_AI_RealValidation/보조자료/상품_실측_QA_20270101.json.gz',import.meta.url)
const {products}=JSON.parse(gunzipSync(readFileSync(source)))
const observations={"E450536":[{"subtype":"comparison_group_top","comfort":"good","fit":"over","values":{"back_length":74.5,"chest_width":76.5,"shoulder_width":58.0,"sleeve_center_back_length":91.0}} ],
"7533014":[{"subtype":"coat","comfort":"good","fit":"regular","values":{"back_length":119.5,"chest_width":66.5,"shoulder_width":58.0,"sleeve_length":60.5}},{"subtype":"blouson","comfort":"good","fit":"regular","values":{"back_length":65.0,"chest_width":62.0,"shoulder_width":52.0,"sleeve_center_back_length":86.5}} ],
"4652853":[{"subtype":"puffer_jacket","comfort":"good","fit":"over","values":{"back_length":72.0,"chest_width":81.0,"shoulder_width":59.0,"sleeve_center_back_length":96.5}} ],
"E482868":[{"subtype":"denim_pants","comfort":"good","fit":"over","values":{"front_rise":34.0,"hem_width":29.5,"hip_circumference":140.5,"inseam":78.0,"thigh_width":47.5,"waist_circumference":114.0}} ],
"4664068":[{"subtype":"skirt","comfort":"good","fit":"regular","values":{"hem_width":60.0,"hip_width":47.0,"waist_width":36.75}},{"subtype":"comparison_group_skirt","comfort":"good","fit":"regular","values":{"hem_width":60.5,"hip_circumference":100.5,"waist_circumference":76.0}} ],
"5698169":[{"subtype":"comparison_group_skirt","comfort":"good","fit":"over","values":{"hem_width":62.5,"hip_circumference":104.5,"waist_circumference":80.0}},{"subtype":"skirt","comfort":"good","fit":"over","values":{"hem_width":65.0,"hip_width":52.0,"waist_width":41.75}}]}

function trial(key,fit){
  const p=products.find(t=>t.source_product_key===key)
  const sizes=p.sizes.map(s=>({...s,id:s.size_id,label:s.size_label}))
  const garments=observations[key].map(({subtype,comfort,fit,values},i)=>({
    id:"g"+i,subtype,comfort,fit,normalized_measurements:Object.entries(values).flatMap(([code,value])=>{
      const axis=sizes.flatMap(s=>s.normalized_measurements).find(m=>m.code===code)
      return axis?[{...axis,value}]:[]
    })
  }))
  const e=buildFitEvidence({sizes,garments,classification:{garment_type_code:p.garment_type_code},
    product_name:p.product_name,user_preference:fit?{source:"ownerExplicit",value:fit}:null})
  const input=JSON.parse(modelRequest(e,"probe","gpt-6-luna").messages[1].content)
  assert.equal(input.sizes.length,sizes.length)
  assert.equal(input.userPreference,fit??null)
  const byCode=code=>Object.keys(input.metricDefinitions).find(k=>input.metricDefinitions[k][0]===code)
  const role=code=>input.wear.byMetric[byCode(code)][1]
  const upper=code=>Math.max(...Object.entries(input.wear.ranges).filter(([k])=>k.startsWith(byCode(code)+".")).map(([,v])=>v[4]))
  return {input,e,role,upper}
}

test("E450536 chest and shoulder reductions cannot be described by a similar sleeve",()=>{
  const {role,upper}=trial("E450536","over")
  assert.equal(role("sleeve_center_back_length"),"support")
  assert.equal(role("chest_width"),"wear")
  assert.equal(upper("chest_width"),-7.5)
  assert.equal(upper("shoulder_width"),-7)
})
test("7533014 coat and blouson stay separate and length is silhouette",()=>{
  const {input,role,e}=trial("7533014")
  assert.equal(role("back_length"),"silhouette")
  assert.deepEqual(input.wear.observations.map(row=>row[1]),["differentType","differentType"])
  assert(Object.values(e.facts).some(x=>x.code==="back_length"&&x.delta===-54.5))
})
test("4652853 full range exposes the adverse width even for the largest option",()=>{
  const {upper,role}=trial("4652853","over")
  assert.equal(upper("chest_width"),-12)
  assert.equal(role("back_length"),"silhouette")
})
test("E482868 the three adverse axes retain the requested over fit",()=>{
  const {role,upper}=trial("E482868","over")
  for(const key of ["waist_circumference","hip_circumference","thigh_width"]){
    assert.equal(role(key),"wear")
    assert(upper(key)<0)
  }
})
test("4664068 width and circumference stay separate and smaller hips need a valid gain",()=>{
  const {role,e}=trial("4664068","regular")
  assert.equal(role("waist_width"),"wear")
  assert.equal(role("hip_width"),"wear")
  assert.equal(role("hem_width"),"silhouette")
  const hips=Object.values(e.facts).filter(x=>x.code==="hip_width").sort((a,b)=>a.target-b.target)
  assert(!benefitMatches("moreSpace",hips[0],hips[1]))
  assert(benefitMatches("closerToGood",hips[0],hips[1]))
})
test("5698169 a 36 cm increase in hem width is a change to silhouette",()=>{
  const {role,e}=trial("5698169","over")
  assert.equal(role("hem_width"),"silhouette")
  assert(Object.values(e.facts).some(x=>x.code==="hem_width"&&x.delta===36))
  assert.equal(role("waist_width"),"wear")
})
test("an unsupported claim of added layering space fails without changing the choice",()=>{
  const e=buildFitEvidence(seamlessDownSnapshot())
  const base={schemaVersion:"fit_decision_v2",contextKey:"trial",verdict:"conditional",primarySizeID:"s5",
    alternativeSizeID:null,reasonRefs:["s5.m1.g1"],riskRefs:[],conditionCode:"layering",alternativeBenefitRefs:[],
    alternativeCostRefs:[],uncertaintyCodes:[],holdEvidenceBySize:[],missingEvidenceCodes:[]}
  assert.throws(()=>decodeDecision(e,base,"trial"),err=>err.issue==="roomDirection")
  assert.equal(decodeDecision(e,{...base,conditionCode:"thinInner"},"trial").decision.primarySizeID,e.sizes[4].id)
  assert.equal(decodeDecision(e,{...base,primarySizeID:"s6",reasonRefs:["s6.m1.g1"]},"trial").decision.primarySizeID,e.sizes[5].id)
})
test("explicit feedback splits the same garment type, never leaking free text",()=>{
  const s=seamlessDownSnapshot()
  s.garments.push({...s.garments[0],id:"another",area_feedback:{chest:"small",notes:"secret",hip:"unknown"}})
  assert.deepEqual(areaFeedback(s.garments[1]),{chest:"small"})
  const m=buildFitEvidence(s).modelInput
  assert.equal(m.closet.cohorts.length,2)
  assert.equal(m.wear.observations.filter(x=>x[2].chest==="small").length,1)
  assert(!JSON.stringify(m).includes("secret"))
})
test("closer fit and shorter or longer conditions need evidence in the stated direction",()=>{
  const e=buildFitEvidence(seamlessDownSnapshot())
  const event={schemaVersion:"fit_decision_v2",contextKey:"trial",verdict:"conditional",primarySizeID:"s6",
    alternativeSizeID:null,reasonRefs:["s6.m1.g1"],riskRefs:[],conditionCode:"closerFit",alternativeBenefitRefs:[],
    alternativeCostRefs:[],uncertaintyCodes:[],holdEvidenceBySize:[],missingEvidenceCodes:[]}
  assert.throws(()=>decodeDecision(e,event,"trial"),err=>err.issue==="roomDirection")
  const length={...event,reasonRefs:["s6.m3.g1"],conditionCode:"longerLength"}
  assert.throws(()=>decodeDecision(e,length,"trial"),err=>err.issue==="lengthDirection")
  assert.equal(decodeDecision(e,{...length,conditionCode:"shorterLength"},"trial").decision.conditionCode,"shorterLength")
})
test("a missing judgment can state a verified range without inventing a size",()=>{
  const {e}=trial("4652853","over")
  const key=Object.keys(e.modelInput.metricDefinitions).find(k=>e.modelInput.metricDefinitions[k][0]==="chest_width")
  const event={schemaVersion:"fit_decision_v2",contextKey:"trial",verdict:"insufficientEvidence",primarySizeID:null,
    alternativeSizeID:null,reasonRefs:[],riskRefs:[],conditionCode:null,alternativeBenefitRefs:[],
    alternativeCostRefs:[],uncertaintyCodes:[],holdEvidenceBySize:[],missingEvidenceCodes:["fit"],explanation:{knownMetric:key}}
  const {decision}=decodeDecision(e,event,"trial")
  assert.match(decision.guidance,/가슴 단면 치수는 잘 맞는 옷보다 12.*cm 작아요/)
  assert.equal(decision.primarySizeID,null)
})
test("a generic one piece group alone does not imply a torso join",()=>{
  const s=seamlessDownSnapshot()
  s.classification={garment_type_code:"comparison_group_onepiece"}
  const m=buildFitEvidence(s).modelInput
  assert(!m.policy.primary.flat().includes("torso_length"))
  assert(!m.wear.core.includes("torso"))
  assert(m.wear.core.includes("hip"))
})
test("QA model eligibility is consistent before and after consent and unavailable in production",async()=>{
  const {fitQAConfiguration}=await import('./fit-store.mjs')
  const base={provider:"openai",model:"gpt-6-luna"}
  let n=0
  const allowed={enabled:async model=>{n++;return model==="gpt-6.1-terra"}}
  for(const flags of [[false,"1.3",true],[true,null,true],[true,"1.3",false]])
    assert.equal(await fitQAConfiguration(base,allowed,...flags),base)
  assert.equal(n,0)
  for(let i=0;i<2;i++)assert.equal((await fitQAConfiguration(base,allowed,true,"1.3",true)).model,"gpt-6.1-terra")
  assert.equal(await fitQAConfiguration(base,{enabled:async()=>false},true,"1.3",true),base)
  assert.equal(await fitQAConfiguration(base,{enabled:async()=>{throw Error()}},true,"1.3",true),null)
})
test("conditional and ordinary selections reuse exactly the same role constraints",()=>{
  const schema=modelRequest(buildFitEvidence(seamlessDownSnapshot()),"k","gpt-6-sol").response_format.json_schema.schema
  for(const branch of schema.properties.judgment.anyOf.slice(0,2)){
    for(const ref of ["primaryRoles","pick"]){
      assert.equal(branch.properties[ref].$ref,"#/$defs/"+ref)
      assert.ok((schema.$defs[ref].anyOf??schema.$defs[ref].enum).length)
    }
  }
})
for (const [code,part] of [["chest_width","가슴"],["thigh_width","허벅지"]]) {
  test("being smaller than an item rated large does not imply tightness in "+code,async()=>{
    const {guidance}=await import("./fit-wear.mjs")
    const e={modelInput:{sizes:[{comparable:true}],wear:{core:[code.split("_")[0]],observations:[]}},
      facts:{r:{candidateKey:"s1",code,good:0,delta:-16.5},b:{candidateKey:"s1",code,good:1,delta:2.5}}}
    const d={verdict:"tryOn",riskRefs:["r"],reasonRefs:["b"]}
    const choice=guidance(e,d)
    assert(!choice.includes("조일"))
    assert(choice.includes(part))
    e.facts.r.good=1
    assert(!guidance(e,d).includes("조일"))
    e.facts.b.delta=-2.5
    assert(guidance(e,d).includes("조일"))
  })
}
test("pair evidence exhaustively contains only factual gains; the model can always decline them",async()=>{
  const {expandModelDecision}=await import("./fit-verdict.mjs")
  const e=buildFitEvidence(seamlessDownSnapshot())
  const schema=modelRequest(e,"qa","gpt-6.1-terra").response_format.json_schema.schema
  const allowed=schema.$defs.pick.enum
  for(let i=1;i<=7;i++)assert(allowed.includes("s"+i))
  assert(allowed.includes("s5>s6:m1.g1:moreSpace"))
  assert(!allowed.includes("s6>s5:m1.g1:moreSpace"))
  const as=pick=>({schemaVersion:"fit_decision_v2",contextKey:"qa",uncertaintyCodes:[],
    judgment:{verdict:"tryOn",pick,primaryRoles:{"m1.g1":"topReason","m2.g1":"risk","m3.g1":"skip"},alternativeCosts:[]}})
  const unpack=pick=>expandModelDecision(as(pick),schema)
  assert.throws(()=>unpack("s6>s5:m1.g1:moreSpace"),e=>e.issue==="pair")
  assert.equal(unpack("s5").alternativeSizeID,null)
  for(const pick of allowed){
    const d=unpack(pick)
    const response=decodeDecision(e,d,"qa").decision
    assert.equal(response.alternativeSizeID!==null,pick.includes(">"))
  }
})
test("hold has a nonempty, exact set of evidence axes for every eligible option",async()=>{
  const {expandModelDecision}=await import("./fit-verdict.mjs")
  const e=buildFitEvidence(seamlessDownSnapshot())
  const schema=modelRequest(e,"k","gpt-6.1-terra").response_format.json_schema.schema
  const hold=schema.properties.judgment.anyOf.find(x=>x.properties.verdict.enum.includes("hold"))
  const all=hold.properties.holdEvidenceBySize
  assert.equal(all.required.length,7)
  const raw={schemaVersion:"fit_decision_v2",contextKey:"k",uncertaintyCodes:[],
    judgment:{verdict:"hold",holdEvidenceBySize:Object.fromEntries(all.required.map(s=>[s,["m1.g1","m2.g1"]]))}}
  const d=expandModelDecision(raw,schema)
  assert.equal(decodeDecision(e,d,"k").decision.holdEvidenceBySize.length,7)
  for(const refs of [[],["s2.m1.g1"],["m1.g1","m1.g1"],["m4.g9"]]){
    raw.judgment.holdEvidenceBySize.s1=refs
    assert.throws(()=>expandModelDecision(raw,schema))
  }
})
