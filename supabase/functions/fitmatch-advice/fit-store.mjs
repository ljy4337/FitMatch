// Resolve the same grant for a consent check and a paid request. This checks
// access only. No model call may occur until analyzeFit verifies actual consent.
export async function fitQAConfiguration(config, storage, qa, validation, enabled) {
  if (!enabled || !qa || validation !== "1.3" || config?.provider !== "openai" ||
      config.model !== "gpt-6-luna") return config
  try {
    if (await storage.enabled("gpt-6.1-terra") === true) return { ...config, model: "gpt-6.1-terra" }
  } catch { return null }
  return config
}

// User JWT is mandatory for gathering facts. The privileged client only manages
// the grant-bound call budget and the immutable candidate for an explicit save.
export function fitStorage(userClient,service,owner,signal) {
  async function rpc(client,name,params) {
    if(!client)throw Error("unavailable")
    const timeout=AbortSignal.timeout(8000)
    // Accounting must also be closed when the caller cancels a request.
    const deadline=signal && name!=="settle" ? AbortSignal.any([signal,timeout]) : timeout
    const {data,error}=await client.rpc("fitmatch_fit_"+name+"_v2",params).abortSignal(deadline)
    if(error)throw Error("unavailable")
    return data
  }
  return {
    enabled:model=>rpc(service,"allowed",{p_owner:owner,p_model:model}),
    read:request=>rpc(userClient,"evidence",{p_request_id:request.requestId,p_product_id:request.productId,
      p_variant_id:request.variantId,p_requested_group:request.requestedGroup}),
    claim:({model,work,trace,tokens,fresh,request,joining})=>rpc(service,"reserve",{p_model:model,p_owner:owner,p_request:request.requestId,
      p_grant:request.consentId,p_work:work,p_trace:trace,p_tokens:tokens,p_fresh:fresh,p_joining:joining}),
    finish:({trace,result,outcome,tokens,usage})=>rpc(service,"settle",{p_usage:usage,p_owner:owner,p_trace:trace,p_result:result,
      p_outcome:outcome,p_tokens:tokens}),
    stage:(value,grant)=>rpc(service,"stage",{p_owner:owner,p_snapshot:value,p_grant:grant}),
  }
}
