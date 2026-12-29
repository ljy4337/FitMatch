import test from "node:test"
import assert from "node:assert/strict"
import {
  adviceRequest, advise, configuration, isQAProject, limiter, observedAdvice, validate,
} from "./core.mjs"

const key = "sk-proj-"+"x".repeat(28)
const google = "AIza"+"z".repeat(28)
const config = value=>configuration(k=>k==="FITMATCH_AI_KEY"?value:undefined)
const compare = {action:"compare",rows:[{label:"가슴단면",value:0.5},{label:"어깨너비",value:1.5}]}
const recommend = {
  action:"recommend",
  rows:[
    "옥스퍼드 셔츠", "코튼 팬츠", "베이직 블레이저", "라운드 스웨트셔츠",
    "플리츠 스커트", "포멀 드레스", "크루넥 티셔츠", "밴딩 팬츠",
    "후드 집업", "폴로 원피스", "트레이닝 맨투맨", "그래픽 스웨트셔츠"
  ].map(label=>({label,value:2}))
}
const respond = content=>Response.json({choices:[{finish_reason:"stop",message:{content:JSON.stringify(content)}}]})
const publicCatalog = labels => ({action:"catalog_style",rows:labels.map(label=>({label,value:0}))})
const garmentContext = (title, category = "") => ({
  action: "garment_context",
  rows: [title,category].map(label => ({label,value:0}))
})
test("legacy recommendation accepts its full twelve row limit",()=>assert.equal(validate(recommend).items.length,12))
for (const credential of [key,google]) for (const input of [compare,recommend]) {
  const c = config(credential)
  test(c.provider+" "+input.action,async()=>{
    const indices=input===compare?[1,0]:[2,1,0]
    let calls=0
    const checked=validate({...input,user_id:"private",url:"private",rows:input.rows.map(x=>({...x,secret:"private"}))})
    const result=await advise(checked,c,async (url,opts)=>{
      calls++
      assert.equal(new URL(url).hostname,credential===key?"api.openai.com":"generativelanguage.googleapis.com")
      assert.equal(opts.headers.get("Authorization"),"Bearer "+credential)
      assert.equal(opts.redirect,"error")
      assert.equal(opts.body.includes("private"),false)
      assert.equal(opts.body.includes(credential),false)
      assert.equal(JSON.parse(opts.body).model,credential===key?"gpt-5.4-mini":"gemini-4-neon")
      return respond({indices})
    })
    assert.deepEqual(result,{action:input.action,indices})
    assert.equal(calls,1)
  })
}
test("old QA secret and explicit model override",()=>{
  assert.equal(configuration(k=>k==="OPENAI_API_KEY"?key:undefined).key,key)
  assert.equal(config(JSON.stringify({provider:"openai",key,model:"gpt-5.4"})).model,"gpt-5.4")
  for (const v of ["","bad",JSON.stringify({provider:"openai",key:google}),JSON.stringify({provider:"unknown",key})]) assert.throws(()=>config(v))
})
test("invalid inputs rejected before inference",()=>{
  for(const request of [{}, {...compare,action:"chat"}, {...compare,rows:compare.rows.slice(0,1)},
    {...compare,rows:[...compare.rows,...compare.rows]}, {...compare,rows:[compare.rows[0],{label:"어깨너비",value:Infinity}]},
    {...recommend,rows:[...recommend.rows,{label:"more",value:0}]}]) assert.throws(()=>validate(request))
})
test("no hallucinated size or out of range indices",async()=>{
  for(const output of [{indices:[1,1]},{indices:[0,2]},{indices:[0.5,1]},{indices:[1]},{indices:[1,0],score:99}])
    await assert.rejects(advise(validate(compare),config(key),async()=>respond(output)))
})
test("quota error is not retried",async()=>{
  let calls=0
  await assert.rejects(advise(validate(compare),config(key),async()=>{calls++;return new Response("",{status:429})}),/provider_limit/)
  assert.equal(calls,1)
})
test("both actions share worker budget per account",()=>{
  const allow=limiter()
  for(let i=0;i<6;i++) assert(allow("u",0))
  assert(!allow("u",1))
  assert(allow("v",1))
  assert(allow("u",60000))
})

test("other key families cannot be sent to the default endpoint",()=>{
  for(const key of ["sk-or-v1-","sk-ant-oat-","sk-","unknown-"]) assert.throws(()=>config(key+"f".repeat(35)))
  assert.equal(config("AQ."+"q".repeat(55)).provider,"gemini")
})
for (const input of [recommend,compare]) test("Claude "+input.action,async()=>{
  const c=config("sk-ant-api03-"+"x".repeat(65))
  const indices=input===compare?[1,0]:[2,1,0]
  const reply=await advise(validate(input),c,async(url,opts)=>{
    assert.equal(new URL(url).host,"api.anthropic.com")
    assert.equal(opts.headers.get("x-api-key"),c.key)
    assert(!opts.headers.has("Authorization"))
    assert.equal(JSON.parse(opts.body).messages.length,1)
    return Response.json({stop_reason:"end_turn",content:[{type:"text",text:JSON.stringify({indices})}]})
  })
  assert.deepEqual(reply.indices,indices)
})

test("catalog style sends public titles only, preserves order, and removes unsupported style guesses",async()=>{
  const names = ["프레피 옥스포드 셔츠","요가 레깅스","무지 반팔","스케이트 티셔츠","코튼 팬츠"]
  const input = publicCatalog(names)
  const clean = validate({
    ...input,
    user_id:"private",
    rows:input.rows.map(row=>({...row,id:"private",size:"private"}))
  })
  const result = await advise(clean,config(key),async(_url,options)=>{
    const payload = JSON.parse(options.body)
    assert.deepEqual(JSON.parse(payload.messages[1].content),names)
    assert.equal(options.body.includes("private"),false)
    return respond({styles:["classic","sport","minimal","street","classic"]})
  })
  assert.deepEqual(result,{action:"catalog_style",styles:["classic","sport","minimal","street",null]})
})

test("catalog style rejects invalid title bounds, nonzero values and semantic duplicates",()=>{
  for(const input of [
    publicCatalog([]),
    publicCatalog(Array.from({length:17},(_,i)=>"코튼 셔츠 "+i)),
    publicCatalog(["   "]),
    publicCatalog(["Classic Oxford"," classic  oxford "]),
    publicCatalog(["x".repeat(81)]),
    publicCatalog(["https://example.com/1"]),
    publicCatalog(["클래식 셔츠\n"]),
    {action:"catalog_style",rows:[{label:"프레피 셔츠",value:1}]}
  ]) assert.throws(()=>validate(input),/input/)
})

test("catalog style rejects extra reply fields, unsupported vocab and mismatched indices",async()=>{
  const input = validate(publicCatalog(["에센셜 폴로", "요가 팬츠"]))
  for(const result of [
    {indices:[0,1]}, {styles:["minimal"]}, {styles:["minimal","tactical"]},
    {styles:["minimal","sport"],sizes:["M","L"]}, {styles:[["minimal"],null]}
  ]) await assert.rejects(advise(input,config(key),async()=>respond(result)),/invalid_response/)
})

test("vetted public style batches cache by exact title order, provider and model",async()=>{
  const names = ["Heritage Button-down Shirt","Essential Oxford"]
  const input = validate(publicCatalog(names))
  let calls=0
  const send = async()=>{calls++;return respond({styles:["classic","minimal"]})}
  const first = await advise(input,config(google),send)
  assert.deepEqual(first.styles,["classic","minimal"])
  first.styles[0] = "street"
  assert.deepEqual((await advise(input,config(google),send)).styles,["classic","minimal"])
  await advise(validate(publicCatalog([...names].reverse())),config(google),send)
  await advise(input,config(key),send)
  await advise(input,config(JSON.stringify({key:google,model:"gemini-alt"})),send)
  assert.equal(calls,4)
})

test("Claude can return aligned optional catalog styles",async()=>{
  const provider = config("sk-ant-api03-"+"x".repeat(65))
  const input = validate(publicCatalog(["프레피 체크 셔츠","가벼운 코튼 셔츠"]))
  const result = await advise(input,provider,async(url,options)=>{
    assert.equal(new URL(url).host,"api.anthropic.com")
    assert.deepEqual(JSON.parse(JSON.parse(options.body).messages[0].content),["프레피 체크 셔츠","가벼운 코튼 셔츠"])
    return Response.json({stop_reason:"end_turn",content:[{type:"text",text:'{"styles":["classic",null]}'}]})
  })
  assert.deepEqual(result,{action:"catalog_style",styles:["classic",null]})
})

test("a network failure returns no fabricated comparison or shopping advice",async()=>{
  for (const action of [compare,recommend]) {
    let calls=0
    await assert.rejects(advise(validate(action), config(key), async()=>{
      calls++
      throw new TypeError("network offline")
    }), /network offline/)
    assert.equal(calls,1)
  }
})


function observedResponse(content, extra = {}) {
  return Response.json({
    model: "gpt-5.4-mini-2026-12-23",
    usage: {prompt_tokens: 120, completion_tokens: 8},
    choices: [{finish_reason: "stop", message: {content}}],
    ...extra,
  })
}

test("garment context accepts only two bounded public text fields in QA and production", () => {
  const input = garmentContext("[Uniqlo] 심리스다운재킷", "아우터 > 다운 & 패딩 > 심리스")
  assert.equal(adviceRequest(input, true).input.action, "garment_context")
  assert.equal(adviceRequest(input, false).input.action, "garment_context")
  for (const illegal of [
    {...input,user_id:"private"},
    {...input,bypass_cache:true},
    {...input,rows:[...input.rows,{label:"L",value:0}]},
    {...input,rows:[{...input.rows[0],owner:"private"},input.rows[1]]},
    {...input,rows:[input.rows[0],{label:"허리단면",value:40}]},
    garmentContext("아우터\n", "재킷"),
    garmentContext("  ", "재킷"),
    garmentContext("x".repeat(81), ""),
    garmentContext("다운 재킷", "x".repeat(161)),
    garmentContext("https://shop.example/1", "재킷")
  ]) {
    for (const qa of [true, false]) assert.throws(() => adviceRequest(illegal, qa), /input/)
  }
})

test("garment context sends a public title and category, then reuses the vetted result", async () => {
  const title = "[Uniqlo] 심리스다운재킷"
  const category = "아우터 > 다운 & 패딩 > 심리스"
  const request = adviceRequest(garmentContext(title, category), true)
  const provider = config(key)
  let calls = 0
  const send = async (_url, options) => {
    calls++
    const payload = JSON.parse(options.body)
    assert.equal(payload.store, false)
    assert.deepEqual(JSON.parse(payload.messages[1].content), {title,category})
    assert.match(payload.messages[0].content, /"down_jacket"/)
    assert.match(payload.messages[0].content, /purchase briefing/)
    return observedResponse('{"subtype":"down_jacket","focus":["chest_width","back_length","sleeve_center_back_length"],"lens":"layering"}')
  }
  const fresh = await observedAdvice(request, provider, send)
  assert.deepEqual(fresh.result, {
    action:"garment_context", subtype:"down_jacket", lens:"layering",
    focus:["chest_width","back_length","sleeve_center_back_length"]
  })
  assert.equal(fresh.meta.cache, "miss")
  assert.equal(fresh.meta.provider_attempted, true)
  assert.equal(fresh.meta.input_tokens, 120)
  fresh.result.focus.push("arbitrary")
  const cached = await observedAdvice(request, provider, send)
  assert.deepEqual(cached.result.focus, ["chest_width","back_length","sleeve_center_back_length"])
  assert.equal(cached.meta.cache, "hit")
  assert.equal(cached.meta.provider_attempted, false)
  assert.equal(cached.meta.output_tokens, null)
  assert.equal(calls, 1)
})

test("garment context admits supported narrow subtypes and a structured unknown", async () => {
  for (const [title, category, subtype, focus] of [
    ["MA-1 봄버 재킷", "", "bomber_jacket", ["shoulder_width","back_length"]],
    ["히트텍 패딩 재킷", "", "padded_jacket", ["chest_width"]],
    ["코튼 커버롤 재킷", "", "coverall_jacket", ["sleeve_length"]],
    ["클래식 블레이저", "", "blazer", ["shoulder_width"]],
    ["데님 재킷", "", "denim_jacket", ["shoulder_width"]],
    ["와이드 데님 팬츠", "", "jeans", ["waist_width","front_rise"]],
    ["컬렉션 14", "아우터 > 폴라 다운 재킷", "down_jacket", ["chest_width"]],
    ["다운 재킷 또는 스웨터", "", "unknown", []]
  ]) {
    const input = adviceRequest(garmentContext(title, category), true)
    const {result,meta} = await observedAdvice(input,config(key),async () =>
      observedResponse(JSON.stringify({subtype,focus})))
    assert.equal(meta.outcome, "success", title)
    assert.deepEqual(result, {action:"garment_context",subtype,focus}, title)
  }
})

test("garment context skips paid inference for unsupported input", async () => {
  for (const title of ["가을 컬렉션 20","다운 패딩 베스트","Padded vest"]) {
    const input = adviceRequest(garmentContext(title), true)
    let calls = 0
    const {result,meta} = await observedAdvice(input,config(key),async () => { calls++; throw Error("unexpected") })
    assert.equal(result, null)
    assert.equal(meta.error_code, "insufficient_evidence")
    assert.equal(meta.provider_attempted, false)
    assert.equal(calls, 0)
  }
})

test("garment context rejects unsupported claims and does not cache them", async () => {
  const input = adviceRequest(garmentContext("울 블레이저 Plus"), true)
  const provider = config(key)
  for (const value of [
    {subtype:"down_jacket",focus:["chest_width"]},
    {subtype:"blazer",focus:["waist_width"]},
    {subtype:"unknown",focus:["chest_width"]},
    {subtype:"blazer",focus:["chest_width","chest_width"]},
    {subtype:"blazer",focus:["chest_width","shoulder_width","back_length","sleeve_length"]},
    {subtype:"blazer",focus:["chest_width"],recommended_size:"L"},
    {subtype:"blazer",focus:["chest_width"],lens:"waist"},
    {subtype:"blazer",focus:["chest_width"],lens:"buy XXL"},
    {subtype:"blazer",focus:[],lens:"layering"},
    {subtype:"blazer",focus:["chest_width"],lens:"layering",message:"a wardrobe"},
    {subtype:"blazer",focus:[],group:"B"}
  ]) {
    const {result,meta} = await observedAdvice(input,provider,async () => observedResponse(JSON.stringify(value)))
    assert.equal(result, null)
    assert.equal(meta.error_code, "invalid_response")
    assert.equal(meta.provider_attempted, true)
    assert.equal(meta.cache, "miss")
  }
  const {result,meta} = await observedAdvice(input,provider,async () => new Response("",{status:429}))
  assert.equal(result, null)
  assert.equal(meta.error_code, "provider_limit")
  assert.equal(meta.upstream_http, 429)
})

test("QA extras use the exact project boundary and a fixed public probe", async () => {
  assert(isQAProject("https://hnkplvyegonlhumlejst.supabase.co/"))
  for (const url of ["http://hnkplvyegonlhumlejst.supabase.co",
    "https://user@hnkplvyegonlhumlejst.supabase.co",
    "https://hnkplvyegonlhumlejst.supabase.co:444",
    "https://hnkplvyegonlhumlejst.supabase.co.example.test",
    "https://unrelated.supabase.co", ""]) assert(!isQAProject(url))
  assert.throws(() => adviceRequest({action:"diagnostic_probe"}, false), /input/)
  assert.throws(() => adviceRequest({action:"diagnostic_probe", rows:[{label:"private"}]}, true), /input/)
  assert.throws(() => adviceRequest({...publicCatalog(["Basic shirt"]), bypass_cache:true}, false), /input/)
  assert.throws(() => adviceRequest({...compare, bypass_cache:true}, true), /input/)
  assert.throws(() => adviceRequest({action:"diagnostic_probe", bypass_cache:"yes"}, true), /input/)

  const call = adviceRequest({action:"diagnostic_probe", bypass_cache:true}, true)
  const {result, meta} = await observedAdvice(call, config(key), async (_url, opts) => {
    const payload = JSON.parse(opts.body)
    assert.deepEqual(JSON.parse(payload.messages[1].content),
      ["Basic cotton shirt", "Oxford button-down shirt", "Running jacket", "Streetwear hoodie"])
    assert.equal(payload.store, false)
    assert(!opts.body.includes(key))
    return observedResponse('{"styles":["minimal","classic","sport","street"]}')
  })
  assert.deepEqual(result, {action:"diagnostic_probe", styles:["minimal","classic","sport","street"]})
  assert.equal(meta.cache, "bypass")
  assert.equal(meta.outcome, "success")
  assert.equal(meta.requested_model, "gpt-5.4-mini")
  assert.equal(meta.response_model, "gpt-5.4-mini-2026-12-23")
  assert.equal(meta.input_tokens, 120)
  assert.equal(meta.output_tokens, 8)
  assert.equal(meta.upstream_http, 200)
  assert.equal(meta.provider_attempted, true)
  assert.equal(meta.provider_responded, true)
  assert.equal(meta.usage_recorded, false)
})

test("invalid or empty probe response cannot pass a connection check", async () => {
  const request = adviceRequest({action:"diagnostic_probe", bypass_cache:true}, true)
  const {result,meta} = await observedAdvice(request,config(key),async () =>
    observedResponse('{"styles":[null,null,null,null]}'))
  assert.equal(result,null)
  assert.equal(meta.error_code,"invalid_response")
  assert.equal(meta.provider_responded,true)
  assert.equal(meta.input_tokens,120)
})

test("cache hit reports no upstream call, bypass skips a read and keeps the shared entry", async () => {
  const input = publicCatalog(["Classic oxford pullover QA observation"])
  const fresh = adviceRequest(input,true)
  const bypass = adviceRequest({...input,bypass_cache:true},true)
  let calls = 0
  const sender = async () => {
    calls++
    return observedResponse(calls === 1 ? '{"styles":["classic"]}' : '{"styles":[null]}')
  }
  const first = await observedAdvice(fresh, config(key), sender)
  assert.equal(first.meta.cache,"miss")
  assert.deepEqual(first.result.styles,["classic"])
  const second = await observedAdvice(bypass, config(key), sender)
  assert.equal(second.meta.cache,"bypass")
  assert.deepEqual(second.result.styles,[null])
  const cached = await observedAdvice(fresh, config(key), sender)
  assert.deepEqual(cached.result.styles,["classic"])
  assert.equal(cached.meta.cache,"hit")
  assert.equal(cached.meta.provider_attempted,false)
  assert.equal(cached.meta.provider_responded,false)
  assert.equal(cached.meta.upstream_http,null)
  assert.equal(cached.meta.input_tokens,null)
  assert.equal(cached.meta.output_tokens,null)
  assert.equal(calls,2)
})

for (const [status,reason] of [[401,"provider_authentication"], [403,"provider_authentication"],
  [429,"provider_limit"], [500,"provider_http"]]) {
  test(`provider HTTP ${status} is recorded without disclosing its body or retrying`, async () => {
    let calls = 0
    const {result,meta} = await observedAdvice(adviceRequest(compare,true),config(key),async () => {
      calls++
      return new Response("private diagnostic data " + key, {status})
    })
    assert.equal(result,null)
    assert.equal(meta.error_code,reason)
    assert.equal(meta.upstream_http,status)
    assert.equal(meta.provider_responded,true)
    assert.equal(meta.input_tokens,null)
    assert(!JSON.stringify(meta).includes("private"))
    assert(!JSON.stringify(meta).includes(key))
    assert.equal(calls,1)
  })
}

for (const [body,reason] of [
  ["", "empty_response"],
  ["not JSON", "invalid_json"],
  [null, "invalid_response"],
  ['{"indices":[1,8]}', 'invalid_response'],
  ['{"indices":[0,1],"size":"XL"}', 'invalid_response'],
]) {
  test(`provider body ${String(body)} never becomes advice when invalid`, async () => {
    const {result,meta} = await observedAdvice(adviceRequest(compare,true),config(key),async () =>
      typeof body === "string" && !body.startsWith("{")
        ? new Response(body,{status:200})
        : observedResponse(body))
    assert.equal(result,null)
    assert.equal(meta.error_code,reason)
    assert.equal(meta.upstream_http,200)
    assert.equal(meta.provider_attempted,true)
  })
}

test("network timeout has a distinct sanitized outcome and invokes the provider once", async () => {
  let calls = 0
  const {result,meta} = await observedAdvice(adviceRequest(compare,true),config(key),async (_url, opts) => {
    calls++
    return await new Promise((_, reject) => {
      const keepAlive = setTimeout(() => reject(new Error("signal was not set")), 200)
      opts.signal.addEventListener("abort", () => {
        clearTimeout(keepAlive)
        reject(new Error("raw error must be omitted"))
      }, {once:true})
    })
  }, 15)
  assert.equal(result,null)
  assert.equal(meta.error_code,"provider_timeout")
  assert.equal(meta.provider_attempted,true)
  assert.equal(meta.provider_responded,false)
  assert.equal(meta.upstream_http,null)
  assert.equal(calls,1)
})

test("network fault and missing model identifiers never fabricate provider success", async () => {
  const failure = await observedAdvice(adviceRequest(compare,true),config(key),async () => {
    throw new TypeError("private vendor error: " + key)
  })
  assert.equal(failure.result,null)
  assert.equal(failure.meta.error_code,"provider_network")
  assert.equal(failure.meta.provider_responded,false)
  assert(!JSON.stringify(failure.meta).includes("private"))
  const unsafe = config(JSON.stringify({key,model:"gpt-"+key}))
  const {meta} = await observedAdvice(adviceRequest(compare,true),unsafe,async () =>
    observedResponse('{"indices":[1,0]}',{model:"gpt-"+key,usage:{prompt_tokens:"7",completion_tokens:-1}}))
  assert.equal(meta.requested_model,null)
  assert.equal(meta.response_model,null)
  assert.equal(meta.input_tokens,null)
  assert.equal(meta.output_tokens,null)
})

test("Claude metadata uses provider token names", async () => {
  const c = config("sk-ant-api03-"+"x".repeat(65))
  const {result,meta} = await observedAdvice(adviceRequest(compare,true),c,async () =>
    Response.json({model:"claude-haiku-4-5-20251001",stop_reason:"end_turn",
      usage:{input_tokens:125,output_tokens:11},
      content:[{type:"text",text:'{"indices":[1,0]}'}]}))
  assert.deepEqual(result,{action:"compare",indices:[1,0]})
  assert.equal(meta.provider,"anthropic")
  assert.equal(meta.requested_model,"claude-haiku-4-5")
  assert.equal(meta.response_model,"claude-haiku-4-5-20251001")
  assert.equal(meta.input_tokens,125)
  assert.equal(meta.output_tokens,11)
})

test("429 details use only allowlisted vendor fields and preserve delay", async () => {
  const { providerLimit } = await import("./qa-requests.mjs")
  const now = Date.UTC(2026,11,24,0,0,0)
  const input = adviceRequest(compare,true)
  const errors = [
    ["rate_limit_exceeded","rate_limit",30],
    ["slow_down","rate_limit",30],
    ["insufficient_quota","quota",null],
    ["credit_balance_exhausted","credit_balance",null],
    ["organization_spend_limit_exceeded","organization_budget",null],
    ["project_spend_limit_exceeded","project_budget",null],
    ["api_key_spend_limit_exceeded","key_budget",null],
    ["private_unknown","unknown_429",30],
  ]
  for (const [code, kind, delay] of errors) {
    const {meta} = await observedAdvice(input,config(key), async () =>
      Response.json({error:{code,message:"secret"+key}}, {status:429,headers:{"Retry-After":"30"}}))
    assert.equal(meta.error_code,"provider_limit")
    assert.equal(meta.upstream_http,429)
    assert.equal(meta.limit_kind,kind)
    assert.equal(meta.retry_after_seconds,delay)
    assert.match(meta.trace_id,/^[0-9a-f-]{36}$/)
    assert(!JSON.stringify(meta).includes(key))
  }
  for (const body of ["", "invalid JSON", "<not-json/>", "x".repeat(4097)]) {
    const result = await providerLimit("openai",new Response(body,{status:429}),null,()=>now)
    assert.deepEqual(result,{kind:"unknown_429",delay:60})
  }
  const rated = headers => Response.json({error:{type:"rate_limit_error"}},{status:429,headers})
  const at = new Date(now+30_000).toUTCString()
  assert.deepEqual(await providerLimit("openai",rated({"Retry-After":at}),null,()=>now),{kind:"rate_limit",delay:30})
  for (const invalid of ["-1","NaN","1.5","01/01/2024"]) {
    assert.deepEqual(await providerLimit("openai",rated({"Retry-After":invalid}),null,()=>now),{kind:"rate_limit",delay:60})
  }
  assert.deepEqual(await providerLimit("openai",rated({"Retry-After":"9".repeat(50)}),null,()=>now),{kind:"rate_limit",delay:null})
  assert.deepEqual(await providerLimit("anthropic",rated({}),null,()=>now),{kind:"rate_limit",delay:60})
  assert.deepEqual(await providerLimit("gemini",rated({}),null,()=>now),{kind:"unknown_429",delay:60})
})

test("concurrent matching QA requests share one confirmed attempt and redact joined usage", async () => {
  const request = adviceRequest(compare,true)
  let calls = 0
  const send = async () => { calls++; return observedResponse('{"indices":[1,0]}') }
  const createCoordination = () => ({
    scope:"qa-dedupe", work:"qa-dedupe-user-action", traceId:crypto.randomUUID(),
    async reserve() { return {kind:"granted"} }, async finish() {},
  })
  const outcomes = await Promise.all(Array.from({length:3}, () =>
    observedAdvice(request,config(key),send,20_000,createCoordination())))
  assert.equal(calls,1)
  assert.equal(new Set(outcomes.map(x=>x.meta.trace_id)).size,3)
  assert.equal(outcomes.filter(x=>x.meta.provider_attempted).length,1)
  for (const item of outcomes.slice(1)) {
    assert.deepEqual(item.result,{action:"compare",indices:[1,0]})
    assert.equal(item.meta.input_tokens,null)
    assert.equal(item.meta.upstream_http,null)
    assert.equal(item.meta.coalesced,true)
  }
})

test("shopping intent accepts only bounded aggregate enums and input-grounded evidence", async () => {
  const { syntheticIntent, validateIntentOutput, validateShoppingIntent } = await import("./shopping-intent.mjs")
  const live = {action:"shopping_intent_v1",mode:"live",profile:{
    long:[{id:"L1",type:"denim",countBucket:"5+"}],
    recent:[{id:"R1",type:"slacks",distinct:3},{id:"R2",type:"blazer",distinct:2}],
  }}
  for (const body of [live,{action:"shopping_intent_v1",mode:"mock",scenario:"denim_slacks"}]) {
    assert.throws(()=>validateShoppingIntent(body))
  }
  const {profile} = validateShoppingIntent(live,{live:true})
  assert.deepEqual(syntheticIntent("denim_slacks"),validateIntentOutput(profile,{
    longTerm:"denim",recentIntent:"slacks",evidence:["L1","R1"],abstain:false,
  }))
  assert.deepEqual(syntheticIntent("sparse"),{longTerm:null,recentIntent:null,evidence:[],abstain:true})
  for (const payload of [
    {...live,profile:{...live.profile,owner:"private"}},
    {...live,profile:{long:[{id:"L1",type:"denim",countBucket:"1"}],recent:[{id:"R1",type:"slacks",distinct:1}]}},
    {...live,profile:{...live.profile,recent:[{id:"R1",type:"slacks",distinct:2,id_value:"private"}]}},
    {...live,profile:{...live.profile,recent:[{id:"R1",type:"jeans",distinct:2}]}},
  ]) assert.throws(()=>validateShoppingIntent(payload,{live:true}))
  for (const outcome of [
    {longTerm:"denim",recentIntent:"cargo",evidence:["L1","R1"],abstain:false},
    {longTerm:"denim",recentIntent:"slacks",evidence:["L1","R2"],abstain:false},
    {longTerm:"denim",recentIntent:"slacks",evidence:["L1","R1"],abstain:false,reason:"invented"},
    {longTerm:"denim",recentIntent:null,evidence:["L1"],abstain:"true"},
  ]) assert.throws(()=>validateIntentOutput(profile,outcome))
})

const qaSettings = (setting, name = "FITMATCH_AI_KEY") => configuration(field =>
  field === "SUPABASE_URL" ? "https://hnkplvyegonlhumlejst.supabase.co" :
    field === name ? setting : undefined)

test("production shopping uses the QA model while legacy actions retain their default", () => {
  const env = field => field === "FITMATCH_AI_KEY" ? key : undefined
  for (const action of ["catalog_style", "garment_context"]) {
    assert.equal(configuration(env, action).model, qaSettings(key).model)
  }
  for (const action of ["recommend", "compare"]) {
    assert.equal(configuration(env, action).model, "gpt-5.4-mini")
  }
})

test("QA OpenAI default uses the verified QA origin and explicit pins win", () => {
  for (const name of ["FITMATCH_AI_KEY","OPENAI_API_KEY","fitmatch test key"]) {
    assert.equal(qaSettings(key,name).model,"gpt-6-luna")
  }
  assert.equal(config(key).model,"gpt-5.4-mini")
  assert.equal(qaSettings(JSON.stringify({key,model:"gpt-5.4-mini"})).model,"gpt-5.4-mini")
  assert.equal(qaSettings(google).model,config(google).model)
  for (const url of ["https://example.supabase.co","https://hnkplvyegonlhumlejst.supabase.co.evil.test"]) {
    assert.equal(configuration(k=>k==="SUPABASE_URL"?url:k==="FITMATCH_AI_KEY"?key:undefined).model,"gpt-5.4-mini")
  }
})

test("QA Luna comparison and garment prompts have bounded JSON and isolated model caches", async () => {
  const input=adviceRequest(garmentContext("심리스다운재킷","아우터 > 다운 > 심리스"),true)
  const mini=qaSettings(JSON.stringify({key,model:"gpt-5.4-mini"}))
  const luna=qaSettings(key)
  const replies=[]
  const send=async (_url,opts)=>{
    const body=JSON.parse(opts.body)
    replies.push(body)
    const value=Array.isArray(JSON.parse(body.messages[1].content))
      ? {indices:[0,1]} : {subtype:"down_jacket",focus:["chest_width","back_length"],lens:"layering"}
    return observedResponse(JSON.stringify(value),{model:body.model})
  }
  await observedAdvice(input,mini,send)
  const result=await observedAdvice(input,luna,send)
  assert.equal(result.meta.requested_model,"gpt-6-luna")
  assert.equal(result.meta.response_model,"gpt-6-luna")
  assert.equal(result.meta.provider_attempted,true)
  assert.equal(result.result.lens,"layering")
  assert.equal((await observedAdvice(input,luna,send)).meta.cache,"hit")
  assert.deepEqual((await observedAdvice(adviceRequest(compare,true),luna,send)).result.indices,[0,1])
  assert.deepEqual(replies.map(r=>r.reasoning_effort),[undefined,"none","none"])
  for (const body of replies.slice(1)) {
    assert.match(body.messages[0].content,/JSON/)
    assert.equal(body.max_completion_tokens,512)
    assert.equal(body.store,false)
    assert.equal(body.response_format.type,"json_object")
  }
})

test("a truncated Luna answer cannot pick measurements or retry on another model", async () => {
  let calls=0
  const {result,meta}=await observedAdvice(adviceRequest(compare,true),qaSettings(key),async()=>{
    calls++
    return observedResponse("",{model:"gpt-6-luna",choices:[{finish_reason:"length",message:{content:'{"indices":[0,1]}'}}]})
  })
  assert.equal(result,null)
  assert.equal(meta.error_code,"invalid_response")
  assert.equal(calls,1)
})

test("explicitly bounded wardrobe and fit findings stand without recent activity", async () => {
  const { validateShoppingIntent, validateIntentOutput } = await import("./shopping-intent.mjs")
  const fit = [{ id:"F1", fit:"semi_over", countBucket:"2-4" }]
  const long = [{ id:"L1", type:"denim", countBucket:"2-4" }]
  const blank = { long:[], recent:[] }
  const parse = profile => validateShoppingIntent({action:"shopping_intent_v1",mode:"live",profile},{live:true}).profile
  assert.throws(() => parse(blank), /insufficient_evidence/)
  assert.deepEqual(parse({ ...blank,long }), { ...blank,long })
  assert.deepEqual(parse({ ...blank,fit }), { ...blank,fit })
  for (const rows of [
    [{ ...fit[0], id:"F2" }], [{ ...fit[0], fit:"comfortable" }], [{ ...fit[0], countBucket:"1" }],
    [fit[0],fit[0]], [{ ...fit[0], measurements:[88] }], null,
  ]) assert.throws(() => parse({ ...blank,fit:rows }), /input/)
  const profile = parse({ ...blank,long,fit })
  const output = { longTerm:"denim",recentIntent:null,preferredFit:"semi_over",abstain:true,evidence:["L1","F1"] }
  assert.deepEqual(validateIntentOutput(profile,output),output)
  assert.throws(() => validateIntentOutput(profile,{ ...output, preferredFit:"over" }))
  assert.throws(() => validateIntentOutput(profile,{ ...output, evidence:["L1"] }))
  assert.throws(() => validateIntentOutput(profile,{ ...output, recentIntent:"slacks",abstain:false }))
})

test("withdrawn consent prevents fresh delivery, including requests with matching input", async () => {
  const { validateShoppingIntent } = await import("./shopping-intent.mjs")
  const request = {
    qa:true, bypassCache:false, probe:false,
    input:{ action:"shopping_intent_v1",profile:validateShoppingIntent({
      action:"shopping_intent_v1",mode:"live",profile:{ long:[{id:"L1",type:"denim",countBucket:"2-4"}],recent:[] }
    },{live:true}).profile },
  }
  let release
  const started = new Promise(resolve => { release = resolve })
  let allowReply
  const response = new Promise(resolve => { allowReply = resolve })
  let revoked = false
  const coordination = {
    scope:"scope",work:"work",traceId:"trace",
    reserve:async () => ({ kind:revoked ? "intent_unavailable" : "granted" }),
    validateDelivery:async () => !revoked,
    finish:async () => {},
  }
  const primary = observedAdvice(request,config(key),async () => { release(); return response },2000,coordination)
  await started
  revoked = true
  const duplicate = await observedAdvice(request,config(key),async () => assert.fail("provider received revoked data"),
    2000,coordination)
  assert.equal(duplicate.result,null)
  assert.equal(duplicate.meta.provider_attempted,false)
  allowReply(respond({longTerm:"denim",recentIntent:null,evidence:["L1"],abstain:true}))
  assert.equal((await primary).result,null)
})
