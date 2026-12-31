// Run both modes separately with deno run --cached-only --allow-env
// http-contract.check.ts qa (and then production). All HTTP is in-memory.
const mode = Deno.args[0]
if (mode !== "qa" && mode !== "production") throw new Error("Expected qa or production")
const qa = mode === "qa"
const base = qa ? "https://hnkplvyegonlhumlejst.supabase.co" : "https://production.example.test"
const fixture = {
  owner: "00000000-0000-4000-8000-000000000101",
  secondOwner: "00000000-0000-4000-8000-000000000102",
  publicKey: "synthetic-public-key",
  serviceKey: "synthetic-service-key",
  providerKey: "sk-proj-" + "a".repeat(32),
}
Deno.env.set("SUPABASE_URL", base)
Deno.env.set("SUPABASE_ANON_KEY", fixture.publicKey)
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", fixture.serviceKey)
Deno.env.set("FITMATCH_AI_KEY", fixture.providerKey)
Deno.env.delete("FITMATCH_QA_SHOPPING_INTENT_LIVE")
Deno.env.delete("FITMATCH_QA_SHOPPING_INTENT_MOCK")
function check(condition: unknown, name: string): asserts condition {
  if (!condition) throw new Error(name)
}
let target: ((request: Request) => Promise<Response>) | undefined
Object.defineProperty(Deno, "serve", {
  value: (handler: (request: Request) => Promise<Response>) => { target = handler },
})
let calls = 0
let writes = 0
let rejectWrite = false
let providerStatus = 200
let providerLag = false
let providerCode = "rate_limit_exceeded"
let retryAfter = "30"
let current = Date.now()
Date.now = () => current
type Limit = { kind: string; until: number }
const holds = new Map<string, Limit>()
const leaseKeys = new Map<string, string>()
let consent = false
let nextAttempt: string | undefined
let fingerprint: string | undefined
let cachedIntent: object | null = null
const sizeUsageOwners: string[] = []
let sizeHold = false
globalThis.fetch = async (input, init) => {
  const req = new Request(input,init)
  const {origin,pathname} = new URL(req.url)
  if (origin === base && pathname === "/auth/v1/user") {
    const token = req.headers.get("authorization")
    if (!["Bearer owner","Bearer second-owner","Bearer anon"].includes(token ?? ""))
      return Response.json({msg:"denied"},{status:401})
    const id = token === "Bearer second-owner" ? fixture.secondOwner : fixture.owner
    return Response.json({id, is_anonymous:token === "Bearer anon", aud:"authenticated",
      app_metadata:{}, user_metadata:{}})
  }
  if (origin === base && pathname.startsWith("/rest/v1/rpc/fitmatch_qa_") &&
      !pathname.endsWith("_record_ai_usage")) {
    check(qa && req.headers.get("apikey") === fixture.serviceKey, "gate must be QA and service only")
    const body = await req.json()
    if (pathname.endsWith("_advice_claim")) {
      check(/^[0-9a-f]{64}$/.test(body.p_scope) && /^[0-9a-f]{64}$/.test(body.p_work) &&
        !JSON.stringify(body).includes(fixture.providerKey), "hashed scopes and no credentials")
      const hold = holds.get(body.p_scope)
      if (hold && hold.until > Date.now() &&
        (!body.p_recheck || ["rate_limit","unknown_429"].includes(hold.kind))) {
        return Response.json({kind:hold.kind,delay:Number.isFinite(hold.until)
          ? Math.ceil((hold.until-Date.now())/1000) : null})
      }
      if (leaseKeys.has(body.p_work)) return Response.json({kind:"duplicate"})
      leaseKeys.set(body.p_work, body.p_lease)
      return Response.json({kind:"granted"})
    }
    if (pathname.endsWith("_advice_finish")) {
      check(leaseKeys.get(body.p_work) === body.p_lease, "finish is scoped to the claimed lease")
      leaseKeys.delete(body.p_work)
      if (body.p_kind) holds.set(body.p_scope,{kind:body.p_kind,
        until: body.p_delay === null ? Infinity : Date.now()+body.p_delay*1000})
      if (body.p_success) holds.delete(body.p_scope)
      return Response.json(null)
    }
    if (pathname.endsWith("_shopping_intent_request")) {
      if (!consent) return Response.json({status:"unavailable"})
      check(/^[0-9a-f]{64}$/.test(body.p_fingerprint), "cache fingerprint shape")
      if (nextAttempt) return Response.json(cachedIntent && fingerprint === body.p_fingerprint
        ? { status:"cached",result:cachedIntent,validUntil:nextAttempt }
        : { status:"unavailable",validUntil:nextAttempt })
      if (body.p_claim) {
        nextAttempt = new Date(Date.now() + 86_400_000).toISOString()
        fingerprint = body.p_fingerprint
      }
      return Response.json({ status:"ready",validUntil:nextAttempt })
    }
    if (pathname.endsWith("_shopping_intent_publish")) {
      check(consent && nextAttempt !== undefined, "intent publish without a lease and consent")
      cachedIntent = body.p_result
      return Response.json(true)
    }
    throw Error("wrong local RPC")
  }
  if (origin === base && pathname === "/rest/v1/rpc/fitmatch_qa_record_ai_usage") {
    check(qa, "writer production escape")
    check(req.headers.get("apikey") === fixture.serviceKey, "writer credential was not service-only")
    const body = await req.json()
    const expected = body.p_action === "garment_context" ? fixture.secondOwner : fixture.owner
    if (body.p_action === "compare" && body.p_user_id === fixture.secondOwner) {
      sizeUsageOwners.push(body.p_user_id)
    } else {
      check(body.p_user_id === expected && body.p_meta, "writer must use authenticated owner")
    }
    check(["compare","diagnostic_probe","garment_context","shopping_intent_v1"].includes(body.p_action),
      "writer attempted an action absent from the existing telemetry constraint")
    check(!JSON.stringify(body).includes("cotton") && !JSON.stringify(body).includes(fixture.providerKey),
      "writer included prompt or credential")
    writes++
    return rejectWrite ? Response.json({message:"private write error"}, {status:500}) : Response.json(null)
  }
  check(origin === "https://api.openai.com", "unexpected upstream endpoint")
  calls++
  if (providerLag) await new Promise(resolve=>setTimeout(resolve,100))
  if (providerStatus !== 200) {
    return Response.json({error:{code:providerCode,message:fixture.providerKey}},
      {status:providerStatus,headers:{"Retry-After":retryAfter}})
  }
  const body = await req.json()
  check(req.headers.get("authorization") === "Bearer "+fixture.providerKey, "upstream missing provider key")
  check(![fixture.owner,fixture.secondOwner].some(id => JSON.stringify(body).includes(id)),
    "provider received user identifier")
  const modelInput = JSON.parse(body.messages[1].content)
  const shopping = qa || !Array.isArray(modelInput) || modelInput.length === 4
  check(body.model === (shopping ? "gpt-6-luna" : "gpt-5.4-mini"), "unexpected default model")
  check(shopping ? body.reasoning_effort === "none" : !("reasoning_effort" in body), "unexpected reasoning effort")
  check(body.store === false && body.response_format.type === "json_object" &&
    body.messages[0].content.includes("JSON"), "bounded JSON instructions")
  let content
  if (Array.isArray(modelInput)) {
    content = modelInput.length === 4 ? {styles:["minimal","classic","sport","street"]} : {indices:[1,0]}
  } else if ("long" in modelInput) {
    check(Object.keys(modelInput).sort().join() === "fit,long,recent" && body.max_completion_tokens === 256 &&
      modelInput.recent[0].type === "slacks" && modelInput.fit[0].fit === "regular", "intent sends aggregates only")
    content = {longTerm:"denim",recentIntent:"slacks",preferredFit:"regular",evidence:["L1","R1","F1"],abstain:false}
  } else if ("options" in modelInput) {
    check(Object.keys(modelInput).sort().join() === "group,options" && modelInput.group === "B" &&
      modelInput.options[0].axes[0].code === "chest_width" && body.max_completion_tokens === 128,
      "size decision sends only reduced evidence")
    content = {option:1,observation:1,hold:sizeHold}
  } else {
    check(Object.keys(modelInput).length === 2 && modelInput.title === "심리스다운재킷" &&
      modelInput.category === "아우터 > 다운 > 심리스", "garment context provider input")
    content = {subtype:"down_jacket",focus:["chest_width","back_length"]}
  }
  return Response.json({model:body.model,usage:{prompt_tokens:100,completion_tokens:6},
    choices:[{finish_reason:"stop",message:{content:JSON.stringify(content)}}]})
}
await import("./index.ts")
function post(token: string | undefined, body: object) {
  check(target, "entry point did not register an HTTP handler")
  const headers = new Headers({"content-type":"application/json"})
  if (token) headers.set("authorization", "Bearer "+token)
  return target(new Request(base+"/functions/v1/fitmatch-advice", {
    method:"POST", headers, body:JSON.stringify(body),
  }))
}
const probe = {action:"diagnostic_probe"}
const garment = {action:"garment_context",rows:[
  {label:"심리스다운재킷",value:0},{label:"아우터 > 다운 > 심리스",value:0},
]}
check((await post(undefined,probe)).status === 401,"unauthenticated probe")
check((await post("anon",probe)).status === 401,"anonymous session probe")
check((await post(undefined,garment)).status === 401,"unauthenticated garment context")
check((await post("anon",garment)).status === 401,"anonymous session garment context")
check(calls === 0 && writes === 0,"anonymous request invoked provider or writer")
const compare = {action:"compare",rows:[{label:"가슴단면",value:0.5},{label:"어깨너비",value:1.5}]}
const size = {action:"size_decision_v1",consent:true,group:"B",options:[
  {count:4,good:0,axes:[{code:"chest_width",delta:3,step:4,weight:1.5,near:2}]},
]}
if (qa) {
  const provider = await post("owner",probe)
  const fresh = await provider.json()
  check(provider.status === 200 && fresh.action === "diagnostic_probe", "probe contract")
  check(fresh.meta.requested_model === "gpt-6-luna" && fresh.meta.response_model === "gpt-6-luna", "QA model receipt")
  check(fresh.meta.usage_recorded && fresh.meta.provider_responded && fresh.meta.input_tokens === 100,
    "fresh usage receipt")
  const cached = await (await post("owner",probe)).json()
  check(cached.meta.cache === "hit" && !cached.meta.provider_attempted && cached.meta.input_tokens === null,
    "cached usage receipt")
  rejectWrite = true
  const bypass = await (await post("owner",{...probe,bypass_cache:true})).json()
  check(!bypass.meta.usage_recorded && bypass.meta.provider_responded && bypass.meta.cache === "bypass",
    "correct receipt after usage write fails")
  const limitResp = await post("owner",probe)
  const app = await limitResp.json()
  check(limitResp.status === 429 && app.meta.limit_kind === "app_limit" &&
    !app.meta.provider_attempted, "separate app probe rate limit")
  rejectWrite = false
  const garmentResponse = await post("second-owner",garment)
  const garmentBody = await garmentResponse.json()
  check(garmentResponse.status === 200 && garmentBody.action === "garment_context" &&
    garmentBody.subtype === "down_jacket" && garmentBody.focus.join() === "chest_width,back_length" &&
    garmentBody.meta.usage_recorded && garmentBody.meta.provider_responded, "garment context contract")
  const cachedGarment = await (await post("second-owner",garment)).json()
  check(cachedGarment.meta.cache === "hit" && !cachedGarment.meta.provider_attempted, "garment cache receipt")
  const skippedGarment = await post("second-owner",{...garment,rows:[
    {label:"소프트 터치",value:0},{label:"24시즌",value:0},
  ]})
  const skipBody = await skippedGarment.json()
  check(skippedGarment.status === 422 && skipBody.error === "insufficient_evidence" &&
    !skipBody.meta.provider_attempted && skipBody.meta.usage_recorded, "garment skip receipt")
  check(Number(calls) === 3 && Number(writes) === 6, "wrong counters after garment call")

  current += 60_000
  providerStatus = 429
  const suppressed = await post("owner",compare)
  const failure = await suppressed.json()
  check(suppressed.status === 429 && suppressed.headers.get("Retry-After") === "30" &&
    failure.meta.upstream_http === 429 && failure.meta.usage_recorded && failure.meta.provider_attempted &&
    failure.meta.error_code === "provider_limit" && failure.meta.limit_kind === "rate_limit" &&
    !JSON.stringify(failure).includes(fixture.providerKey), "provider 429 details")
  current += 29_000
  const blocked = await (await post("owner",compare)).json()
  check(blocked.meta.limit_kind === "rate_limit" && blocked.meta.retry_after_seconds === 1 &&
    !blocked.meta.provider_attempted && blocked.meta.upstream_http === null && Number(calls) === 4,
    "retry at 29s attempted provider")
  current += 1_000
  providerStatus = 200
  const allowed = await post("owner",compare)
  check(allowed.status === 200 && Number(calls) === 5, "explicit retry at 30s blocked")

  current += 60_000
  providerStatus = 429
  providerCode = "credit_balance_exhausted"
  const quota = await (await post("owner",compare)).json()
  check(quota.meta.limit_kind === "credit_balance" && quota.meta.retry_after_seconds === null && Number(calls) === 6,
    "budget classification")
  current += 240_000
  const stillBlocked = await (await post("owner",compare)).json()
  check(stillBlocked.meta.limit_kind === "credit_balance" && !stillBlocked.meta.provider_attempted &&
    Number(calls) === 6, "automatic budget retry")
  providerStatus = 200
  const resumed = await post("owner",{...probe,bypass_cache:true})
  check(resumed.status === 200 && Number(calls) === 7, "explicit budget recheck")

  current += 60_000
  providerLag = true
  const concurrent = await Promise.all(Array.from({length:3}, ()=>post("owner",compare)))
  providerLag = false
  const shared = await Promise.all(concurrent.map(x=>x.json()))
  check(shared.every(x=>x.action === "compare" && x.meta.usage_recorded) && Number(calls) === 8 &&
    shared.filter(x=>x.meta.coalesced).length === 2 && shared.filter(x=>x.meta.provider_attempted).length === 1,
    "duplicates did not share one provider invocation")

  current += 60_000
  const mock = {action:"shopping_intent_v1",mode:"mock",scenario:"denim_slacks"}
  const live = {action:"shopping_intent_v1",mode:"live",profile:{
    long:[{id:"L1",type:"denim",countBucket:"5+"}],
    recent:[{id:"R1",type:"slacks",distinct:3},{id:"R2",type:"blazer",distinct:2}],
    fit:[{id:"F1",fit:"regular",countBucket:"2-4"}],
  }}
  check((await post("owner",mock)).status === 400 && (await post("owner",live)).status === 403 &&
    Number(calls) === 8, "default live request required consent and mock still disabled")
  Deno.env.set("FITMATCH_QA_SHOPPING_INTENT_LIVE","false")
  check((await post("owner",live)).status === 400 && Number(calls) === 8, "server kill switch")
  Deno.env.delete("FITMATCH_QA_SHOPPING_INTENT_LIVE")
  Deno.env.set("FITMATCH_QA_SHOPPING_INTENT_MOCK","true")
  const synthetic = await (await post("owner",mock)).json()
  check(synthetic.mode === "mock" && synthetic.meta.mock && !synthetic.meta.provider_attempted &&
    synthetic.recentIntent === "slacks" && Number(calls) === 8, "mock triggered provider")
  consent = true
  Deno.env.set("FITMATCH_AI_KEY", "sk-ant-api-" + "x".repeat(32))
  const foreign = await post("owner",live)
  check(foreign.status === 403 && Number(calls) === 8, "personal aggregates sent to an unapproved provider")
  Deno.env.set("FITMATCH_AI_KEY", fixture.providerKey)
  const shadow = await (await post("owner",live)).json()
  check(shadow.mode === "live" && shadow.meta.provider_attempted && Number(calls) === 9 &&
    shadow.recentIntent === "slacks" && shadow.preferredFit === "regular" && shadow.validUntil === nextAttempt && cachedIntent, "authorized shadow response")
  current += 60_000
  const cachedShadow = await (await post("owner",live)).json()
  check(cachedShadow.meta.cache === "hit" && !cachedShadow.meta.provider_attempted &&
    Number(calls) === 9 && cachedShadow.validUntil === nextAttempt, "shadow cache triggered provider")
  const revised = await post("owner",{...live,profile:{...live.profile,fit:[]}})
  check(revised.status === 403 && (await revised.json()).validUntil === nextAttempt && Number(calls) === 9,
    "updated evidence bypassed the daily budget or missed the retry time")
  consent = false
  check((await post("owner",live)).status === 403 && Number(calls) === 9, "expired consent exposed cached data")

  current += 60_000
  check((await post(undefined,size)).status === 401 && (await post("anon",size)).status === 401,
    "size decision accepted a missing/anonymous session")
  check((await post("owner",{...size,consent:false})).status === 400 &&
    (await post("owner",{...size,privateGarment:"name"})).status === 400 &&
    Number(calls) === 9, "size decision sent input without consent or containing arbitrary text")
  Deno.env.set("FITMATCH_AI_KEY", "sk-ant-api-" + "x".repeat(32))
  check((await post("owner",size)).status === 403 && Number(calls) === 9,
    "size decision sent derived measurements to a non-OpenAI provider")
  Deno.env.set("FITMATCH_AI_KEY", fixture.providerKey)
  const sizingResponse = await post("owner",size)
  const sizingAnswer = await sizingResponse.json()
  check(sizingResponse.status === 200 && Object.keys(sizingAnswer).sort().join() === "action,hold,meta,observation,option" &&
    sizingAnswer.action === size.action && sizingAnswer.option === 1 && sizingAnswer.observation === 1 &&
    sizingAnswer.hold === false && sizingAnswer.meta.cache === "none" && sizingAnswer.meta.usage_recorded &&
    Number(calls) === 10, "size decision and compare telemetry receipt")
  sizeHold = true
  const secondSize = await (await post("second-owner",size)).json()
  check(secondSize.hold === true && secondSize.meta.cache === "none" && Number(calls) === 11 &&
    sizeUsageOwners.join() === fixture.secondOwner, "size decision result leaked between accounts")

  current += 60_000
  providerLag = true
  const duplicates = await Promise.all([post("owner",size),post("owner",size)])
  providerLag = false
  const duplicateReplies = await Promise.all(duplicates.map(async response => ({status:response.status,value:await response.json()})))
  check(duplicateReplies.filter(x=>x.status===200).length === 1 &&
    duplicateReplies.filter(x=>x.value.meta.error_code==="duplicate_in_progress" && !x.value.meta.provider_attempted).length === 1 &&
    Number(calls) === 12, "sizing duplicate received another request's result or attempted provider twice")

  const fullSize = {...size, options:Array.from({length:12}, () => ({
    count:1000,good:0,axes:[
      "chest_width","sleeve_center_back_length","front_length_shoulder_to_hem",
      "chest_circumference","waist_circumference","hip_circumference","hem_circumference","thigh_circumference",
    ].map(code => ({code,delta:-299.99,step:99.987654321,weight:19.999999,near:1000})),
  }))}
  check(JSON.stringify(fullSize).length > 8192 &&
    (await post("owner",fullSize)).status === 200 && Number(calls) === 13, "valid 12 by 8 size body did not fit")
  check((await post("owner",{...compare,padding:"x".repeat(9000)})).status === 413 &&
    Number(calls) === 13, "existing requests no longer respect the ordinary body limit")

} else {
  Deno.env.set("FITMATCH_QA_SHOPPING_INTENT_MOCK","true")
  Deno.env.set("FITMATCH_QA_SHOPPING_INTENT_LIVE","true")
  check((await post("owner",{action:"shopping_intent_v1",mode:"mock",scenario:"denim_slacks"})).status === 400,
    "production accepted shopping intent")
  check((await post("owner",probe)).status === 400, "production accepted probe")
  check((await post("owner",size)).status === 400 && Number(calls) === 0,
    "production accepted size decision")
  const garmentResponse = await post("second-owner",garment)
  const garmentBody = await garmentResponse.json()
  check(garmentResponse.status === 200 && garmentBody.action === "garment_context" &&
    garmentBody.subtype === "down_jacket" && garmentBody.focus.join() === "chest_width,back_length" &&
    !("meta" in garmentBody), "production public garment context contract")
  const resp = await post("owner",compare)
  const data = await resp.json()
  check(resp.status === 200 && data.action === "compare" && !("meta" in data), "production envelope changed")
  check(Number(calls) === 2 && writes === 0, "production recorded telemetry")
}
console.log(qa ? "QA HTTP handler contract PASS" : "Production-configuration HTTP handler contract PASS")
