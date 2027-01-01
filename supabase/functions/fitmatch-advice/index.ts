import { createClient } from "npm:@supabase/supabase-js@2"
import {
  adviceRequest, configuration, isQAProject, limiter, observedAdvice, usageMeta,
} from "./core.mjs"
import { qaAdvicePolicy, requestDigest, validBlockedLimit } from "./qa-requests.mjs"
import { syntheticIntent, validateIntentOutput, validateShoppingIntent } from "./shopping-intent.mjs"
import { sizeDecisionAction } from "./size-decision.mjs"

import { analyzeFit } from "./fit-analysis.mjs"
import { fitAction } from "./fit-verdict.mjs"
import { fitStorage, fitQAConfiguration } from "./fit-store.mjs"

const env = (name: string) => Deno.env.get(name)
const projectURL = env("SUPABASE_URL")!
const qa = isQAProject(projectURL)
const authOptions = { auth: { persistSession: false, autoRefreshToken: false } }
const allow = limiter()
const allowDiagnostic = limiter(3)
const ordinaryBodyLimit = 8192
const sizeDecisionBodyLimit = 16384
const reply = (body: object, status = 200) =>
  Response.json(body, { status, headers: { "Cache-Control": "no-store" } })
const diagnostic = (meta: ReturnType<typeof usageMeta>, body: object, status: number) =>
  Response.json({ ...body, meta }, { status, headers: {
    "Cache-Control": "no-store",
    ...(meta.retry_after_seconds == null ? {} : { "Retry-After": String(meta.retry_after_seconds) })
  } })
const error = (code: string, status: number) => reply({ error: code }, status)

async function recordUsage(userID: string, action: string, meta: ReturnType<typeof usageMeta>) {
  if (!qa) return
  const serverKey = env("SUPABASE_SERVICE_ROLE_KEY")
  if (!serverKey) return
  try {
    const client = createClient(projectURL, serverKey, authOptions)
    const { error } = await client.rpc("fitmatch_qa_record_ai_usage", {
      p_user_id: userID,
      // The existing telemetry constraint covers comparisons, including this action.
      p_action: action === sizeDecisionAction ? "compare" : action,
      p_meta: meta,
    }).abortSignal(AbortSignal.timeout(1500))
    meta.usage_recorded = error === null
  } catch {
    // The app has independent evidence of the provider outcome and of a
    // missing usage receipt. No raw database or provider error is exposed.
  }
}

// getUser authenticates the token before this helper runs. A stable session
// id keeps a token refresh from starting duplicate provider work.
function verifiedSession(token: string, userId: string): string {
  try {
    const payload = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/")
    const { session_id } = JSON.parse(atob(payload))
    if (typeof session_id === "string" &&
        /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(session_id)) return session_id
  } catch { /* compatibility with a token that omits session_id */ }
  return userId
}

function serviceClient() {
  const key = env("SUPABASE_SERVICE_ROLE_KEY")
  return key ? createClient(projectURL, key, authOptions) : null
}

async function intentStorage(
  profile: { long: unknown[], recent: unknown[], fit?: unknown[] }, owner: string, traceId: string,
  config: ReturnType<typeof configuration>
) {
  const client = serviceClient()
  const fingerprint = await requestDigest(["qa_personal_style_v1", qaAdvicePolicy, config.provider, config.model, profile])
  let validUntil: string | undefined
  return {
    get validUntil() { return validUntil },
    async check(claim: boolean) {
      try {
        const result = await client?.rpc("fitmatch_qa_shopping_intent_request", {
          p_user_id:owner, p_fingerprint:fingerprint, p_trace_id:traceId, p_claim:claim,
        }).abortSignal(AbortSignal.timeout(1500))
        const data = result?.error ? null : result?.data
        if (data?.validUntil != null) {
          if (typeof data.validUntil !== "string" || !Number.isFinite(Date.parse(data.validUntil))) return null
          validUntil = data.validUntil
        } else if ((claim && data?.status === "ready") || data?.status === "cached") {
          return null
        }
        return data
      } catch { return null }
    },
    async publish(value: Record<string, unknown>) {
      const { longTerm, recentIntent, evidence, abstain, preferredFit } = value
      const output = { longTerm, recentIntent, evidence, abstain,
        ...(preferredFit === undefined ? {} : { preferredFit }),
      }
      try {
        const result = await client?.rpc("fitmatch_qa_shopping_intent_publish", {
          p_user_id:owner, p_trace_id:traceId, p_result:output,
        }).abortSignal(AbortSignal.timeout(1500))
        return result?.data === true
      } catch { return false }
    },
  }
}

async function coordinateAdvice(
  config: ReturnType<typeof configuration>,
  request: { input: unknown; qa?: boolean; probe: boolean; bypassCache: boolean },
  owner: string, token: string, traceId: string,
  intent: Awaited<ReturnType<typeof intentStorage>> | null
) {
  const scope = await requestDigest([qa, config.provider, config.model, config.key])
  const work = await requestDigest([qaAdvicePolicy, scope, owner, verifiedSession(token,owner), request.probe, request.input])
  const client = serviceClient()
  const lease = { p_scope:scope, p_work:work, p_lease:traceId }
  async function finish(limit: { kind: string; delay: number | null } | null, success: boolean) {
    // Lease expires if the database is unavailable.
    try {
      await client?.rpc("fitmatch_qa_advice_finish", {
        ...lease, p_kind:limit?.kind ?? null, p_delay:limit?.delay ?? null, p_success:success,
      }).abortSignal(AbortSignal.timeout(1500))
    } catch { /* No transport details are serialized. */ }
  }
  return {
    scope, work, traceId,
    async reserve() {
      if (!client) throw Error("unavailable")
      const { data, error } = await client.rpc("fitmatch_qa_advice_claim", {
        ...lease, p_recheck: request.probe && request.bypassCache,
      }).abortSignal(AbortSignal.timeout(1500))
      if (error || !data || (data.kind !== "granted" && data.kind !== "duplicate" &&
          !validBlockedLimit(data.kind,data.delay))) throw Error("unavailable")
      if (intent && data.kind === "granted" && (await intent.check(true))?.status !== "ready") {
        await finish(null,false)
        return { kind:"intent_unavailable" }
      }
      return data
    },
    finish,
    validateDelivery: intent?.publish,
  }
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return error("method", 405)
  const authorization = request.headers.get("authorization")
  if (!authorization?.startsWith("Bearer ")) return error("authentication_required", 401)
  const declaredLength = Number(request.headers.get("content-length"))
  const bodyLimit = 128 * 1024 // v2 transports verified option IDs, never arbitrary prompts
  if (!request.body || declaredLength > bodyLimit) return error("size", 413)
  const client = createClient(projectURL, env("SUPABASE_ANON_KEY")!, authOptions)
  const { data, error: authError } = await client.auth.getUser(authorization.slice(7))
  if (authError || !data.user || data.user.is_anonymous) return error("invalid_session", 401)

  let requestData
  let intentRequest
  try {
    const reader = request.body.getReader()
    const buffer = new Uint8Array(bodyLimit)
    let offset = 0
    while (true) {
      const { done, value } = await reader.read()
      if (done) break
      if (offset + value.length > buffer.length) {
        await reader.cancel()
        return error("size", 413)
      }
      buffer.set(value, offset)
      offset += value.length
    }
    const oversized = Math.max(offset, declaredLength || 0) > ordinaryBodyLimit
    let body
    try { body = JSON.parse(new TextDecoder().decode(buffer.subarray(0, offset))) }
    catch (cause) {
      if (oversized) return error("size", 413)
      throw cause
    }
    if (body?.action === fitAction) {
      if (!allow(data.user.id, Date.now())) return error("slow_down", 429)
      const authenticated = createClient(projectURL, env("SUPABASE_ANON_KEY")!, {
        ...authOptions, global: { headers: { Authorization: authorization } },
      })
      let config = null
      try { config = configuration(env, fitAction) } catch { /* measurement data remains available */ }
      const enabled = env("FITMATCH_FIT_AI_ENABLED")
      try {
        const storage = fitStorage(authenticated, serviceClient(), data.user.id, request.signal)
        config = await fitQAConfiguration(config, storage, qa, data.user.app_metadata?.fit_validation,
          enabled === undefined || enabled === "true")
        return reply(await analyzeFit(body, {
          owner: data.user.id,
          storage,
          enabled: enabled === undefined || enabled === "true",
          config, signal: request.signal,
          log: (meta: unknown) => console.info(JSON.stringify(meta)),
        }))
      } catch (cause) {
        if (cause instanceof Error && cause.message === "invalid_request") return error("invalid_request", 400)
        if (cause instanceof Error && cause.message === "stale") return error("stale", 409)
        return error("unavailable", 503)
      }
    }
    if (oversized && (!qa || body?.action !== sizeDecisionAction ||
        Math.max(offset, declaredLength || 0) > sizeDecisionBodyLimit)) return error("size", 413)
    if (body?.action === "shopping_intent_v1" && qa) {
      const liveSetting = env("FITMATCH_QA_SHOPPING_INTENT_LIVE")
      const parsed = validateShoppingIntent(body, {
        mock: env("FITMATCH_QA_SHOPPING_INTENT_MOCK") === "true",
        live: liveSetting === undefined || liveSetting === "true",
      })
      intentRequest = parsed
      requestData = { input: { action: body.action, profile: parsed.profile }, qa, probe: false, bypassCache: false }
    } else {
      requestData = adviceRequest(body, qa)
    }
  } catch (cause) {
    return (cause instanceof Error && cause.message === "insufficient_evidence")
      ? error("insufficient_evidence",422) : error("invalid_request",400)
  }

  const action = requestData.probe ? "diagnostic_probe" : requestData.input.action
  const now = Date.now()
  const traceId = qa ? crypto.randomUUID() : null
  if (!allow(data.user.id, now) ||
      ((requestData.probe || requestData.bypassCache) && !allowDiagnostic(data.user.id, now))) {
    // Refuse unbounded database writes and all upstream calls during an app burst.
    if (!qa) return error("slow_down", 429)
    const meta = { ...usageMeta(null, now, traceId), error_code: "slow_down", limit_kind: "app_limit" }
    return diagnostic(meta, { error: "slow_down" }, 429)
  }

  if (intentRequest?.mode === "mock") {
    const meta = { ...usageMeta(null, now, traceId), outcome: "success" as const, mock: true }
    const result = syntheticIntent(intentRequest.scenario)
    await recordUsage(data.user.id, action, meta)
    return reply({ action, mode: "mock", ...result, meta })
  }

  let config
  try {
    config = configuration(env, action)
  } catch {
    if (!qa) return error("not_configured", 503)
    const meta = { ...usageMeta(null, now, traceId), error_code: "not_configured" }
    await recordUsage(data.user.id, action, meta)
    return reply({ error: "not_configured", meta }, 503)
  }

  const profile = intentRequest?.profile
  if (action === sizeDecisionAction && config.provider !== "openai") {
    const meta = { ...usageMeta(config, now, traceId), error_code: "size_decision_unavailable" }
    await recordUsage(data.user.id, action, meta)
    return diagnostic(meta, { error: "size_decision_unavailable" }, 403)
  }
  if (profile && config.provider !== "openai") {
    const meta = { ...usageMeta(config, now, traceId), error_code: "intent_unavailable" }
    await recordUsage(data.user.id, action, meta)
    return diagnostic(meta, { error: "intent_unavailable" }, 403)
  }
  const intent = profile && traceId ? await intentStorage(profile, data.user.id, traceId, config) : null
  if (intent && profile) {
    const state = await intent.check(false)
    if (state?.status === "cached") {
      try {
        const result = validateIntentOutput(profile, state.result)
        const meta = { ...usageMeta(config, now, traceId), cache:"hit" as const, outcome:"success" as const }
        await recordUsage(data.user.id, action, meta)
        return reply({ action, mode:"live", ...result, validUntil: intent.validUntil, meta })
      } catch {
        return error("analysis_failed",502)
      }
    }
    if (state?.status !== "ready") {
      const meta = { ...usageMeta(config, now, traceId), error_code:"intent_unavailable" }
      await recordUsage(data.user.id, action, meta)
      return diagnostic(meta, { error: "intent_unavailable", validUntil: intent.validUntil }, 403)
    }
  }

  const coordination = traceId
    ? await coordinateAdvice(config, requestData, data.user.id, authorization.slice(7), traceId, intent) : null
  const { result, meta } = await observedAdvice(requestData, config, fetch, 20_000, coordination)
  if (qa) await recordUsage(data.user.id, action, meta)
  if (result) return reply(qa
    ? { ...result, ...(intent ? { validUntil: intent.validUntil } : {}), meta }
    : result)
  if (meta.error_code === "intent_unavailable")
    return diagnostic(meta, { error: "intent_unavailable", validUntil: intent?.validUntil }, 403)
  if (meta.error_code === "insufficient_evidence") {
    return reply({ error: "insufficient_evidence", meta }, 422)
  }
  const limited = meta.error_code === "provider_limit" || meta.error_code === "slow_down"
  const code = limited ? meta.error_code! : "analysis_failed"
  if (qa) return diagnostic(meta, { error: code }, limited ? 429 : 502)
  return error(code, limited ? 429 : 502)
})
