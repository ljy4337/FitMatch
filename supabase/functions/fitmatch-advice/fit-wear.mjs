// The classification and axis identities have already been verified by the
// evidence RPC. This module never classifies a product from the display name.
const upper = ["chest"]
const lower = ["waist","hip","thigh"]
const body = ["chest","waist","hip"]
const support = {
  top:upper, polo:upper, shirt:["chest","shoulder"], knit:upper, sweatshirt:upper,
  sleeveLess:["chest","armhole"],knitVest:["chest","armhole"],
  structuredOuter:["chest","shoulder"], outer:upper, puffer:upper, vest:["chest","armhole"],
  pants:lower, shorts:lower, joggers:lower, legging:lower, skirt:["waist","hip"],
  dress:body, onePiece:[...body,"torso"], homewear:body, baseLayer:upper,
  bra:["underbust","chest"],innerBottom:["waist","hip"],unclassified:[]
}
const areaNames = {
  chest:"가슴",waist:"허리",hip:"엉덩이",thigh:"허벅지",shoulder:"어깨",armhole:"암홀",
  torso:"몸통 길이",underbust:"밑가슴",length:"기장",hem:"밑단",sleeve:"소매",rise:"밑위",
  neck:"목둘레",arm:"팔",other:"그 밖의 부위"
}
const garment = {
  top:"상의",polo:"폴로 셔츠",shirt:"셔츠나 블라우스",knit:"니트",sweatshirt:"맨투맨이나 후드",
  sleeveLess:"민소매",knitVest:"니트 조끼",structuredOuter:"재킷",outer:"아우터",puffer:"패딩",
  vest:"조끼",pants:"바지",shorts:"반바지",joggers:"조거 팬츠",legging:"레깅스",skirt:"스커트",
  dress:"원피스",onePiece:"원피스나 점프슈트",homewear:"홈웨어",baseLayer:"같은 용도의 상의",
  bra:"브라",innerBottom:"이너 하의"
}
export function area(code) {
  if (/^(under_bust_|andar_bra_band_)/.test(code)) return "underbust"
  if (/^(gathered_body_width|chest_)/.test(code)) return "chest"
  if (/^(front_rise|back_rise)$/.test(code))return "rise"
  if (/^torso_length$/.test(code))return "torso"
  if (/^sleeve_/.test(code))return "sleeve"
  if (/^(upper_arm_|arm_)/.test(code))return "arm"
  if (/^(neck_|collar_)/.test(code))return "neck"
  if (/length$|^inseam$|^outseam$/.test(code))return "length"
  const key=String(code).split("_")[0]
  return Object.hasOwn(areaNames,key)?key:"other"
}

export function wearGuide(policy,product,metricDefinitions,groups,rows) {
  const core=[...support[policy.id]]
  if(product.subtype==="coat" || product.subtype==="trench_coat")core.push("hip")
  // A generic group carries no proof of a special structure or torso join.
  if(policy.id==="onePiece" && product.subtype==="comparison_group_onepiece")core.splice(core.indexOf("torso"),1)
  const byMetric={}
  const present=new Set(), paired=new Set()
  for(const [key,[code,,,,component]] of Object.entries(metricDefinitions)){
    const bodyPart=area(code)
    const role=component!=="main" || policy.id==="unclassified"?"limited":
      core.includes(bodyPart)?"wear":
      ["length","rise","hem"].includes(bodyPart)?"silhouette":
      ["shoulder","armhole","arm","thigh","hip","chest","waist"].includes(bodyPart)?"fit":"support"
    byMetric[key]=[bodyPart,role]
    if(role==="wear")present.add(bodyPart)
  }
  for(const {modelMeasurements} of rows)for(const [m,,refs] of modelMeasurements)
    if(refs.length && byMetric[m][1]==="wear")paired.add(byMetric[m][0])
  // Range across the whole set, not an optimum or a threshold. This exposes
  // when option labels get bigger but every actual measurement is still smaller.
  const spread=new Map()
  for(const {modelMeasurements} of rows)for(const [m,value,refs] of modelMeasurements){
    const [part,role]=byMetric[m]
    if(!["wear","fit"].includes(role))continue
    for(const [,g,delta] of refs){
      const key=m+"."+g
      if(!spread.has(key))spread.set(key,{part,role,values:[],center:value-delta})
      spread.get(key).values.push(delta)
    }
  }
  const ranges=Object.fromEntries([...spread].map(([key,{part,role,values,center}])=>[
    key,[part,role,center,Math.min(...values),Math.max(...values),values.length]
  ]))
  const observations=groups.filter(g=>g.stats.size>0).map(g=>[
    g.key,g.subtype.startsWith("comparison_group_") || product.subtype.startsWith("comparison_group_")
      || g.subtype==="unknown"?"typeUnknown":g.subtype===product.subtype?"sameType":"differentType",
    g.areas
  ])
  return {core,byMetric,ranges,absentFromComparableChart:core.filter(x=>!present.has(x)),
    noMatchingWardrobeBasis:core.filter(x=>present.has(x)&&!paired.has(x)),observations}
}

export function areaFeedback(item){
  return Object.fromEntries(["chest","waist","hip","shoulder","thigh","length","sleeve","torso","armhole"]
    .flatMap(k=>["good","small","large"].includes(item.area_feedback?.[k])?[[k,item.area_feedback[k]]]:[]))
}

const gapMessages={
  fit:"상품의 핏 정보가 없어 실측 차이가 디자인 때문인지 구분하기 어려워요.",
  structure:"옷의 구조를 확인하기 어려워 실제로 움직일 때의 여유를 가늠하기 어려워요.",
  stretch:"신축성이 확인되지 않아 몸을 움직일 때 얼마나 늘어날지 알기 어려워요.",
  measurements:"같은 방식으로 잰 치수가 부족해 어디가 조일지 판단하기 어려워요.",
  feedback:"비교한 옷이 잘 맞았는지 알 수 없어 편한 범위를 가늠하기 어려워요.",
  bodyChart:"옷의 실측만으로는 몸에 닿는 부분의 착용감을 가늠하기 어려워요.",
  comparableGarment:"같은 방식으로 비교할 옷이 부족해요.",
  coverage:"주요 부위를 함께 비교하기 어려워 착용 여유를 판단하기 어려워요."
}
const joinParts=keys=>[...new Set(keys)].slice(0,3).map(k=>areaNames[k]).join("·")
function knownComparison(e,key) {
  const {wear,metricDefinitions}=e.modelInput
  const part=wear.byMetric[key]?.[0]
  if(!part || part==="other")return "확인된 실측은 표에서 볼 수 있어요."
  const [,,unit,shape]=metricDefinitions[key]
  // Never attribute the range of several unlike observations to one garment.
  const matching=Object.entries(e.facts).filter(([ref])=>ref.split(".")[1]===key).map(([,fact])=>fact)
  const label=areaNames[part]+(shape==="FLAT_WIDTH"?" 단면":shape==="CIRCUMFERENCE"?" 둘레":"")
  if(unit==="cm" && matching.length && new Set(matching.map(f=>f.cohortKey)).size===1 &&
     matching.every(f=>f.good===1 && f.count===1)) {
    const low=Math.min(...matching.map(f=>f.delta)), high=Math.max(...matching.map(f=>f.delta))
    const small=Math.min(Math.abs(low),Math.abs(high)), large=Math.max(Math.abs(low),Math.abs(high))
    if((high<0 || low>0) && [small,large].every(x=>Math.abs(Math.round(x*100)-x*100)<1e-7)){
      const span=[...new Set([small,large].map(x=>Number(x.toFixed(2))))].join("~")
      const aim=e.modelInput.userPreference
      const width=["FLAT_WIDTH","CIRCUMFERENCE"].includes(shape)
      const note=!width?"":aim==="slim" && low>0?" 원하시는 슬림핏보다 넉넉할 수 있어요.":
        aim==="over" && high<0?" 원하시는 오버핏보다 여유가 적을 수 있어요.":""
      return "비교한 사이즈의 "+label+" 치수는 잘 맞는 옷보다 "+span+"cm "+(high<0?"작아요.":"커요.")+note
    }
  }
  return "내 옷과 "+label+" 치수는 비교할 수 있어요."
}
function missingText(e,decision,known) {
  const {product,policy,wear}=e.modelInput
  const [why]=decision.missingEvidenceCodes
  const absent=wear.absentFromComparableChart,unpaired=wear.noMatchingWardrobeBasis
  let cause=gapMessages[why]
  const partial=product.scope==="partialComponents"
  if(partial)cause="일부 구성품의 치수로는 세트 전체의 착용감을 판단하기 어려워요."
  else if(["coverage","measurements"].includes(why)){
    if(absent.length)cause="상품에서 비교할 수 있는 "+joinParts(absent)+" 치수가 없어 착용 여유를 판단하기 어려워요."
    else if(unpaired.length)cause=joinParts(unpaired)+" 치수를 내 옷과 같은 기준으로 비교할 수 없어 조일지 판단하기 어려워요."
  }
  const visible=knownComparison(e,known)
  const action=partial?"각 구성품의 실측을 따로 확인해 보세요.":
    (unpaired.length && !absent.length || why==="comparableGarment")?
    "같은 기준으로 잰 잘 맞는 "+(garment[policy.id]??"같은 종류의 옷")+" 한 벌을 등록하면 도움이 돼요.":
    why==="feedback"?"비교한 옷의 착용감을 남겨 보세요.":null
  return [visible,cause,action].filter(Boolean).join(" ")
}

// The model chooses the benefit's purpose. Validate only its factual predicate.
export function benefitMatches(goal,alt,base) {
  if(!alt || !base || alt.target===base.target)return false
  const k=area(alt.code)
  if(goal==="closerToGood")return alt.good>0 && Math.abs(alt.delta)<Math.abs(base.delta)
  if(goal==="moreSpace")return ["chest","waist","hip","thigh","underbust","armhole","arm"].includes(k) && alt.target>base.target
  if(goal==="lessVolume")return ["chest","waist","hip","thigh"].includes(k)&&alt.target<base.target && base.delta>0
  return false
}
export function guidance(e,d,explanation) {
  if(!e.modelInput.wear)return null
  if(d.verdict==="insufficientEvidence")return missingText(e,d,explanation?.knownMetric)
  const lines=[]
  const conditions={
    thinInner:"이너를 얇게 입을 때만 고려해 보세요. 겹쳐 입을 공간은 실측만으로 알 수 없어요.",
    layering:"두꺼운 이너와 함께 입을 때는 여밈과 팔 움직임도 확인해 보세요.",
    closerFit:"몸에 더 붙는 핏을 원할 때 고려해 보세요.",
    moreRoom:"여유 있는 핏을 원할 때 고려해 보세요.",
    similarFit:"지금 입는 옷과 비슷한 핏을 원할 때 고려해 보세요.",
    shorterLength:"짧은 기장을 원할 때 고려해 보세요.",longerLength:"긴 기장을 원할 때 고려해 보세요."
  }
  if(conditions[d.conditionCode])lines.push(conditions[d.conditionCode])
  const risks=d.riskRefs.map(r=>e.facts[r])
  // A smaller garment than an oversized, unreviewed or ill-fitting one
  // is not evidence of constriction. Opposing well-fitting observations
  // describe variation and cannot be collapsed to one adverse sign.
  const selected=[...risks,...d.reasonRefs.map(r=>e.facts[r])]
  const reference=f=>f.good>0 && !e.modelInput.wear.observations.some(([id,,areas])=>
    id===f.cohortKey && ["large","small"].includes(areas[area(f.code)]))
  const reduced=risks.filter(f=>f.delta<0 && reference(f) && e.modelInput.wear.core.includes(area(f.code))
    && area(f.code)!=="torso" && !Object.values(e.facts).some(g=>g.candidateKey===f.candidateKey &&
      area(g.code)===area(f.code) && reference(g) && g.delta>=0))
  if(reduced.length)lines.push(joinParts(reduced.map(f=>area(f.code)))+" 치수가 잘 맞던 옷보다 작아 움직일 때 조일 수 있어요.")
  if(risks.some(f=>!reference(f)) && selected.some(reference))
    lines.push("잘 맞던 옷과 다른 착용 평가의 옷을 구분해 보세요.")
  if(e.modelInput.sizes.some(s=>!s.comparable) && !lines.length)
    lines.push("실측을 비교할 수 없는 사이즈도 있어요.")
  const shoulders=risks.filter(f=>area(f.code)==="shoulder")
  const allRefs=selected
  if(shoulders.some(f=>allRefs.some(g=>area(g.code)==="sleeve" && g.cohortKey===f.cohortKey && g.delta*f.delta<0)))
    lines.push("어깨와 소매 치수가 반대 방향으로 달라요. 어깨선과 소매를 잰 시작점을 확인해 보세요.")
  else if(shoulders.some(f=>f.delta>0) && !allRefs.some(f=>area(f.code)==="shoulder" && f.delta<0))
    lines.push("어깨가 넓어 봉제선 위치가 달라질 수 있어요.")
  else if(shoulders.length)lines.push("어깨선이 어디에 놓이는지 확인해 보세요.")
  if(d.verdict==="tryOn" && !shoulders.length && !reduced.length){
    const check=joinParts(risks.map(f=>area(f.code)).filter(k=>k!=="other"))
    lines.push(check?check+" 부분이 움직일 때도 편한지 확인해 보세요.":"입어 보고 움직일 때 불편한 곳이 없는지 확인해 보세요.")
  }
  if(explanation?.benefit){
    const what=areaNames[area(e.facts[d.alternativeBenefitRefs[0]].code)]
    const why={closerToGood:"치수가 잘 맞던 옷에 더 가까워요.",moreSpace:"치수가 더 커서 여유를 원할 때 고려할 수 있어요.",lessVolume:"치수가 더 작아 부피감을 줄이고 싶을 때 고려할 수 있어요."}
    lines.push("대안은 "+what+" "+why[explanation.benefit])
  }
  return lines.join(" ") || null
}
