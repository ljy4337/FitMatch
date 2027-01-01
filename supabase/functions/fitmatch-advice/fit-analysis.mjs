import { requestDigest } from "./qa-requests.mjs"
import { buildFitEvidence } from "./fit-evidence.mjs"
import { parseRequest, expandModelDecision, decodeDecision, displayFacts, binding, fitVersion, modelRequest, promptVersion } from "./fit-verdict.mjs"

function checkSnapshot(raw, request, owner) {
  if (raw?.request_id!==request.requestId || raw.owner_id!==owner || raw.product_id!==request.productId ||
    raw.variant_id!==request.variantId || raw.requested_group!==request.requestedGroup ||
    !/^[a-f0-9]{64}$/.test(raw.input_version) || !Array.isArray(raw.sizes) ||
    raw.sizes.length!==request.sizeIds.length || new Set(raw.sizes.map(s=>s.id)).size!==raw.sizes.length ||
    !raw.sizes.every(s=>request.sizeIds.includes(s.id))) throw Error("stale")
}

async function openAI(config,body,transport,signal,meta) {
  const timer=AbortSignal.timeout(20000)
  const deadline=signal?AbortSignal.any([signal,timer]):timer
  let response
  meta.attempted=true
  try {
    response=await transport(config.url,{method:"POST",signal:deadline,redirect:"error",
      headers:{"Content-Type":"application/json",Authorization:"Bearer "+config.key},
      body:JSON.stringify(body)})
  } catch(error) {
    throw Error(error?.name==="TimeoutError" || timer.aborted ? "timeout" : "provider")
  }
  meta.http=response.status
  if(!response.ok)throw Error(response.status===429?"quota":"provider")
  try {
    const result=await response.json()
    const usage=result.usage
    meta.responseModel=typeof result.model==="string" && /^gpt-[a-z0-9._-]{1,90}$/i.test(result.model) ? result.model : null
    const details=usage?.prompt_tokens_details
    const valid=n=>Number.isSafeInteger(n) && n>=0 && n<=usage?.prompt_tokens?n:null
    meta.cachedInput=valid(details?.cached_tokens)
    meta.cacheWrites=valid(details?.cache_write_tokens??details?.cache_creation_tokens)
    if(Number.isInteger(usage?.prompt_tokens) && Number.isInteger(usage?.completion_tokens)){
      meta.inputTokens=usage.prompt_tokens
      meta.outputTokens=usage.completion_tokens
    }
    const reply=result.choices?.[0]
    if(result.choices?.length!==1 || reply.finish_reason!=="stop" || reply.message?.refusal ||
      typeof reply.message?.content!=="string")throw Error()
    return JSON.parse(reply.message.content)
  } catch {throw Error(timer.aborted?"timeout":"invalidResponse")}
}

const reasons=new Set(["unavailable","consentRequired","disabled","tooLarge","quota","duplicate","provider",
  "stale","timeout","invalidResponse","soldOut","nonApparel","noComparableData"])
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms))

/** @param {object} body
 * @param {{owner:string, storage:ReturnType<typeof import("./fit-store.mjs").fitStorage>,
 * enabled:boolean, config:ReturnType<typeof import("./core.mjs").configuration>|null,
 * transport?:typeof fetch, signal?:AbortSignal, log?:(meta:object)=>void}} options
 */
export async function analyzeFit(body,{owner,storage,enabled,config,transport=fetch,signal,log=()=>{}}) {
  const request=parseRequest(body)
  const start=Date.now()
  const meta={trace:crypto.randomUUID(),requestId:request.requestId,build:request.build??null,
    schema:fitVersion,model:config?.model??null,prompt:promptVersion,attempted:false,cacheHit:false,
    inputTokens:null,outputTokens:null,validated:false}
  try {
    signal?.throwIfAborted()
    const raw=await storage.read(request)
    checkSnapshot(raw,request,owner)
    const e=buildFitEvidence(raw)
    meta.count=e.sizes.length
    meta.policy=e.policyVersion
    const base={schemaVersion:fitVersion,requestId:request.requestId,ownerId:owner,
      productId:raw.product_id,variantId:raw.variant_id,requestedGroup:raw.requested_group,
      groupCode:raw.group_code,productName:raw.product_name,sourceURL:raw.source_url??null,color:raw.color??null,
      ...(typeof raw.variant_key==="string" ? {sourceVariantKey:raw.variant_key} : {}),
      createdAt:new Date().toISOString(),inputVersion:raw.input_version,policyVersion:e.policyVersion,
      promptVersion,model:meta.model,traceId:meta.trace,cacheHit:false,
      sizes:e.sizes.map(({id,label,stock,measurements,original_measurements})=>({
        id,label,stock,measurements,
        originalMeasurements:original_measurements.map(({key,label,value,unit,source,parser,uncomparable_reason})=>
          ({key,label,value,unit,source,parser,uncomparableReason:uncomparable_reason})),
      })),
      garments:e.garments,facts:displayFacts(e),decision:null,origin:"measurementsOnly",directRecordIds:[]}
    async function publish(result) {
      signal?.throwIfAborted()
      if(result.origin==="ai"){
        const current=await storage.read(request)
        checkSnapshot(current,request,owner)
        if(current.input_version!==raw.input_version)throw Error("stale")
      }
      signal?.throwIfAborted()
      const staged=await storage.stage(result,result.origin==="ai"?request.consentId:null)
      if(!staged || staged.requestId!==request.requestId || staged.ownerId!==owner ||
        staged.productId!==request.productId || staged.variantId!==request.variantId ||
        staged.inputVersion!==result.inputVersion || staged.origin!==result.origin)throw Error("stale")
      meta.origin=staged.origin
      meta.reason=staged.failureCode
      return staged
    }
    async function measurements(failureCode) {
      const noData=failureCode==="noComparableData" || failureCode==="nonApparel"
      const state=noData?"noComparableData":failureCode==="consentRequired"?"consentRequired":"unavailable"
      meta.reason=failureCode
      meta.origin="measurementsOnly"
      const result={...base,state,failureCode}
      if(noData || request.checkOnly)return result
      // If durable staging is unavailable these facts are still safe to display.
      // The app must obtain a save receipt before putting them in history.
      try { return await publish(result) } catch {signal?.throwIfAborted();return result}
    }
    if(e.status!=="ready")return await measurements(e.status==="noPurchasableOptions"?"soldOut":
      e.status==="nonApparel"?"nonApparel":"noComparableData")
    if(!enabled)return await measurements("disabled")
    if(config?.provider!=="openai" || config.url!=="https://api.openai.com/v1/chat/completions")
      return await measurements("unavailable")

    if(!request.consent){
      try { if(await storage.enabled(config.model)!==true)return await measurements("disabled") }
      catch { return await measurements("unavailable") }
      return await measurements("consentRequired")
    }

    let claimed=false
    let decision
    let validated=null
    let failure="unavailable"
    let issue=""
    try {
      const work=await binding(e,owner,request.productId,request.variantId,raw.input_version,config.model,request.consentId)
      // A fresh call must not accept another attempt's answer, even for the
      // same user and unchanged inputs. Only trusted cache hits reuse a trace.
      const contextFor=async trace=>(await requestDigest([work,trace])).slice(0,24)
      const modelBody=modelRequest(e,await contextFor(meta.trace),config.model)
      const tokens=new TextEncoder().encode(JSON.stringify(modelBody)).length+modelBody.max_completion_tokens
      let lease
      // Concurrent workers join the single in-flight generation via PostgreSQL.
      // They never independently retry an expired or failed model invocation.
      for(let i=0;i<45;i++){
        signal?.throwIfAborted()
        lease=await storage.claim({model:config.model,work,trace:meta.trace,tokens,fresh:request.reanalyze===true && i===0,
          request,joining:i>0})
        if(lease?.kind!=="pending")break
        await delay(500)
      }
      if(lease?.kind==="cached"){
        meta.cacheHit=true
        decision=lease.value
      }else if(lease?.kind==="granted"){
        claimed=true
        signal?.throwIfAborted()
        const sentAt=Date.now()
        try {
          const wire=await openAI(config,modelBody,transport,signal,meta)
          decision=expandModelDecision(wire,modelBody.response_format.json_schema.schema)
        }
        finally { meta.providerMs=Date.now()-sentAt }
      }else throw Error(lease?.kind==="pending"?"duplicate":lease?.kind??"unavailable")
      validated=decodeDecision(e,decision,await contextFor(meta.cacheHit?lease.trace:meta.trace))
      meta.validated=true
    }catch(error){
      failure=reasons.has(error?.message)?error.message:"unavailable"
      // Store only a validator-owned predicate name, never rejected content.
      if(failure==="invalidResponse" && /^[a-zA-Z]{1,15}$/.test(error?.issue??""))issue=":"+error.issue
    }finally{
      if(claimed){
        const tokens=meta.inputTokens===null?null:meta.inputTokens+meta.outputTokens
        try {
          const closed=await storage.finish({trace:meta.trace,result:validated?decision:null,
            outcome:validated?"ready":failure+issue,tokens,
            usage:{model:meta.responseModel,attempted:meta.attempted,input:meta.inputTokens,output:meta.outputTokens,
              cached:meta.cachedInput,writes:meta.cacheWrites,ms:meta.providerMs,http:meta.http}})
          if(!closed){validated=null;failure="unavailable"}
        } catch {validated=null;failure="unavailable"}
      }
    }
    signal?.throwIfAborted()
    if(!validated)return await measurements(failure)
    return await publish({...base,...validated,state:"ready",origin:"ai",failureCode:null,cacheHit:meta.cacheHit})
  } finally {
    log({...meta,elapsedMs:Date.now()-start})
  }
}
