import test from "node:test"
import assert from "node:assert/strict"
import { configuration, validate, advise, limiter } from "./core.mjs"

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
