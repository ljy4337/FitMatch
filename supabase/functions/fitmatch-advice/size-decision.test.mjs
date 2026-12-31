import test from "node:test"
import assert from "node:assert/strict"
import { adviceRequest, configuration, observedAdvice } from "./core.mjs"
import { sizeDecisionAction as action } from "./size-decision.mjs"

const axis = {code:"chest_width", delta:3, step:4, weight:1.5, near:2}
const coat = {count:4, good:0, axes:[axis,{...axis,code:"shoulder_width",delta:-4}]}
const body = {action, consent:true, group:"B", options:[coat, {...coat,axes:[{...axis,delta:7},coat.axes[1]]}]}
const openAI = configuration(key => key === "FITMATCH_AI_KEY" ? "sk-proj-" + "x".repeat(28) : undefined)
const pick = {option:2, observation:2, hold:false}
const response = answer => Response.json({
  model:openAI.model, usage:{prompt_tokens:133,completion_tokens:10},
  choices:[{finish_reason:"stop",message:{content:JSON.stringify(answer)}}],
})
function coordinate(overrides = {}) {
  return {scope:"test-scope", work:"test-work", traceId:crypto.randomUUID(),
    reserve:async () => ({kind:"granted"}), finish:async () => {}, ...overrides}
}

test("sizing requires QA, exact allowed fields, and current consent", () => {
  assert.throws(() => adviceRequest(body,false), /input/)
  for (const fields of [
    {consent:false}, {consent:"true"}, {consent:undefined}, {group:"B\n"}, {group:"tops"},
    {product:"private"}, {owner:"private"}, {model:"chosen-by-client"}, {bypass_cache:true},
    {options:[]}, {options:Array(13).fill(coat)}, {options:{0:coat}},
  ]) assert.throws(() => adviceRequest({...body,...fields},true), /input/)
  assert.deepEqual(adviceRequest(body,true), {
    input:{action,sizeDecision:{group:"B",options:body.options}},qa:true,probe:false,bypassCache:false,
  })
})

test("unordered, incompatible or out-of-bound evidence is rejected", () => {
  for (const option of [
    {...coat,id:"private"}, {...coat, count:0}, {...coat,count:1001}, {...coat,count:1.5},
    {...coat,good:5}, {...coat,good:-1}, {...coat,axes:[]},
    {...coat,axes:[{...axis,name:"private"},coat.axes[1]]},
    {...coat,axes:[{...axis,code:"arbitrary"},coat.axes[1]]},
    {...coat,axes:[axis, axis]}, {...coat,axes:[coat.axes[1], axis]},
    {...coat,axes:[axis]}, {...coat,axes:[axis,{...coat.axes[1], near:-1}]},
    ...[{delta:0.001}, {delta:0.001e-10}, {delta:-300.01}, {delta:"3"}, {delta:Infinity}, {step:0}, {step:100.01},
        {weight:0}, {weight:20.01}, {near:5}, {near:1.5}].map(fields =>
          ({...coat,axes:[{...axis,...fields},coat.axes[1]]})),
  ]) assert.throws(() => adviceRequest({...body,options:[coat,option]},true), /input/)
  const largestOptions = Array.from({length:12}, () => ({
    count:1000, good:0, axes:[
      "chest_width","chest_circumference","shoulder_width","back_length","front_length_shoulder_to_hem",
      "total_length","sleeve_length","sleeve_center_back_length",
    ].map(code => ({...axis,code,delta:-299.99,step:100,weight:20,near:1000})),
  }))
  assert.equal(adviceRequest({...body,options:largestOptions},true).input.sizeDecision.options.length,12)
  const decimal = {...coat,axes:[{...axis,delta:1.01},coat.axes[1]]}
  assert.equal(adviceRequest({...body,options:[decimal]},true).input.sizeDecision.options[0].axes[0].delta,1.01)
})

test("sizing sends aggregates only to OpenAI with no store and an output cap", async () => {
  const request = adviceRequest(body,true)
  let finished = false
  let calls = 0
  const send = async (url, options) => {
    calls++
    assert.equal(new URL(url).host,"api.openai.com")
    const outbound = JSON.parse(options.body)
    assert.equal(outbound.store,false)
    assert.equal(outbound.max_completion_tokens,128)
    assert.deepEqual(outbound.response_format,{type:"json_object"})
    assert.deepEqual(JSON.parse(outbound.messages[1].content),{group:"B",options:body.options})
    assert.equal(outbound.messages.length,2)
    return response(pick)
  }
  const ran = await observedAdvice(request,openAI,send,2_000,coordinate({
    finish:async (limit, success) => {
      assert.equal(limit,null)
      assert.equal(success,true)
      finished = true
    },
  }))
  assert.deepEqual(ran.result,{action,...pick})
  assert.equal(ran.meta.input_tokens,133)
  assert.equal(ran.meta.outcome,"success")
  assert.equal(ran.meta.cache,"none")
  assert.equal(finished,true)
  const other = await observedAdvice(request,openAI,send,2_000,coordinate({work:"other-owner"}))
  assert.equal(other.meta.cache,"none")
  assert.equal(calls,2)
})

test("sizing rejects out-of-range indices, invalid types and extra model text even for a hold", async () => {
  const request = adviceRequest(body,true)
  for (const invalid of [
    {...pick,option:0}, {...pick,option:3}, {...pick,option:1.5}, {...pick,observation:0,hold:true},
    {...pick,observation:3}, {...pick,hold:"false"}, {...pick,reason:"untrusted"}, null,
  ]) {
    const answer = await observedAdvice(request,openAI,async () => response(invalid),2_000,coordinate())
    assert.equal(answer.result,null)
    assert.equal(answer.meta.error_code,"invalid_response")
  }
  const hold = await observedAdvice(request,openAI,async () => response({...pick,hold:true}),2_000,coordinate())
  assert.deepEqual(hold.result,{action,...pick,hold:true})
})

test("sizing fails closed outside the QA OpenAI lease and does not deliver duplicates", async () => {
  const request = adviceRequest(body,true)
  const deny = async () => assert.fail("must not call provider")
  for (const [input, config, lease] of [
    [{...request,qa:false},openAI,coordinate()],
    [request,{...openAI,provider:"gemini"},coordinate()],
    [request,{...openAI,url:"https://invalid.example.test"},coordinate()],
    [request,openAI,null],
  ]) {
    const denied = await observedAdvice(input,config,deny,2_000,lease)
    assert.equal(denied.result,null)
    assert.equal(denied.meta.error_code,"size_decision_unavailable")
    assert.equal(denied.meta.provider_attempted,false)
  }

  let start, answer
  const didStart = new Promise(resolve => { start = resolve })
  const next = new Promise(resolve => { answer = resolve })
  const leader = observedAdvice(request,openAI,async () => { start(); return next },2_000,coordinate())
  await didStart
  const duplicate = await observedAdvice(request,openAI,deny,2_000,
    coordinate({reserve:async () => ({kind:"duplicate"})}))
  assert.equal(duplicate.result,null)
  assert.equal(duplicate.meta.error_code,"duplicate_in_progress")
  assert.equal(duplicate.meta.provider_attempted,false)
  const budget = await observedAdvice(request,openAI,deny,2_000,
    coordinate({reserve:async () => ({kind:"project_budget",delay:null})}))
  assert.equal(budget.result,null)
  assert.equal(budget.meta.limit_kind,"project_budget")
  assert.equal(budget.meta.provider_attempted,false)
  answer(response(pick))
  assert.deepEqual((await leader).result,{action,...pick})
})

test("purchase guidance negotiates actionable try-on while keeping the legacy contract", async () => {
  const current = adviceRequest({...body, guidance:true},true)
  const legacy = adviceRequest(body,true)
  const fitting = {...pick, hold:true, try_on:true}
  const execute = (request, output) => observedAdvice(request,openAI,
    async () => response(output),2_000,coordinate())
  assert.deepEqual((await execute(current, fitting)).result, {action,...fitting})
  assert.equal((await execute(current, {...fitting, hold:false})).result, null)
  assert.equal((await execute(current, pick)).result, null)
  assert.equal((await execute(legacy, fitting)).result, null)
  assert.deepEqual((await execute(legacy, pick)).result, {action,...pick})
})
