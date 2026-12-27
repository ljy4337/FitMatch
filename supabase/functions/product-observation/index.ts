import "jsr:@supabase/functions-js/edge-runtime.d.ts"
import { createClient } from "npm:@supabase/supabase-js@2"

import { ensureRawAnalysis, AnalysisError, isDefinitiveAnalysisRejection } from "./ai-service.ts"

const jsonHeaders = {
  "Content-Type": "application/json; charset=utf-8",
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: jsonHeaders })
}

function isDomainIngestionError(code: string | undefined): boolean {
  return code === "P0001" || code?.startsWith("22") === true ||
    code?.startsWith("23") === true
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") {
    return jsonResponse({ error: "method_not_allowed" }, 405)
  }

  const authorization = request.headers.get("Authorization")
  if (!authorization) {
    return jsonResponse({ error: "authentication_required" }, 401)
  }

  const supabaseURL = Deno.env.get("SUPABASE_URL")
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")
  if (!supabaseURL || !anonKey || !serviceRoleKey) {
    return jsonResponse({ error: "server_configuration_error" }, 500)
  }

  const isAIQA = new URL(supabaseURL).hostname === "hnkplvyegonlhumlejst.supabase.co"
  let body: { payload?: Record<string, unknown>; prepare_closet?: boolean; analyze_observation?: string; mode?: string }
  try {
    const raw = await request.text()
    if (new TextEncoder().encode(raw).length > 1_200_000) return jsonResponse({ error: "request_too_large" }, 413)
    body = JSON.parse(raw)
    if (!body || typeof body !== "object" || Array.isArray(body)) return jsonResponse({ error: "invalid_json" }, 400)
  } catch {
    return jsonResponse({ error: "invalid_json" }, 400)
  }
  let primaryVariantKey: string | undefined
  if (body.mode !== undefined) {
    if (!isAIQA) return jsonResponse({ error: "primary_disabled" }, 403)
    if (body.mode !== "ai_primary" || Object.keys(body).some(key => !["payload", "mode"].includes(key))
        || !body.payload || typeof body.payload !== "object" || Array.isArray(body.payload)) {
      return jsonResponse({ error: "invalid_primary_mode" }, 400)
    }
    const variants = body.payload.variants
    if (!Array.isArray(variants) || variants.length !== 1 || !variants[0]
        || typeof variants[0].external_variant_id !== "string" || !variants[0].external_variant_id.trim()) {
      return jsonResponse({ error: "primary_variant_required" }, 422)
    }
    // The payload already identifies one exact parsed variant. This is not a
    // first-of-many choice, category inference, or an AI readiness decision.
    primaryVariantKey = variants[0].external_variant_id
  }
  if (
    !(isAIQA && (body.prepare_closet === true || typeof body.analyze_observation === "string")) && (
    !body.payload ||
    typeof body.payload !== "object" ||
    Array.isArray(body.payload))
  ) {
    return jsonResponse({ error: "payload_must_be_object" }, 400)
  }

  // Validate the caller's signed-in user JWT before creating the server-only
  // client. The service role never leaves this Edge Function.
  const userClient = createClient(supabaseURL, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  })
  const { data: authData, error: authError } = await userClient.auth.getUser()
  if (authError || !authData.user || (isAIQA && authData.user.is_anonymous)) {
    return jsonResponse({ error: "invalid_session" }, 401)
  }

  const adminClient = createClient(supabaseURL, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  })
  if (isAIQA && (body.prepare_closet === true || typeof body.analyze_observation === "string")) {
    const { data: observations, error } = await adminClient.rpc("fitmatch_ai_raw_closet_observations", { p_user_id: authData.user.id })
    if (error || !Array.isArray(observations)) return jsonResponse({ error: "ai_closet_preparation_failed" }, 503)
    if (body.prepare_closet === true) return jsonResponse({ observation_ids: observations })
    const requestedObservationID = body.analyze_observation!.toLowerCase()
    if (!observations.includes(requestedObservationID)) return jsonResponse({ error: "observation_not_owned" }, 403)
    try {
      await ensureRawAnalysis(adminClient, authData.user.id, requestedObservationID)
      return jsonResponse({ status: "completed" })
    } catch (error) {
      // A failed owned receipt remains ineligible in server candidate authority.
      // Report its terminal failure explicitly without blocking other Closet rows.
      if (isDefinitiveAnalysisRejection(error)) {
        return jsonResponse({ status: "blocked", observation_id: requestedObservationID, reason: (error as AnalysisError).code })
      }
      return jsonResponse({ error: error instanceof AnalysisError ? error.code : "ai_analysis_failed" }, error instanceof AnalysisError ? error.status : 503)
    }
  }
  const { data: ingestion, error: ingestionError } = await adminClient
    .rpc("fitmatch_vnext_ingest_product_observation", {
      p_payload: body.payload,
      p_actor_id: authData.user.id,
    })
  if (ingestionError) {
    if (!isDomainIngestionError(ingestionError.code)) {
      console.error("vNext ingestion failed", { code: ingestionError.code })
      return jsonResponse({ error: "server_processing_failed" }, 500)
    }

    return jsonResponse(
      {
        error: "observation_rejected",
        detail: ingestionError.message,
      },
      422,
    )
  }

  const observationID = ingestion?.observation?.observation_id
  const processingID = ingestion?.processing?.observation_id
  if (
    typeof observationID !== "string" ||
    observationID !== processingID ||
    typeof ingestion?.processing?.product_id !== "string"
  ) {
    return jsonResponse({ error: "invalid_ingestion_response" }, 500)
  }

  let primaryTarget: unknown
  if (primaryVariantKey !== undefined) {
    const { data: target, error: targetError } = await adminClient.rpc("fitmatch_ai_primary_ingested_target", {
      p_user_id: authData.user.id, p_observation_id: observationID,
      p_product_id: ingestion.processing.product_id, p_source_variant_key: primaryVariantKey,
    })
    if (targetError || !target) return jsonResponse({ error: "primary_target_unavailable" }, 422)
    primaryTarget = target
  }
  // The persisted receipt confirms ingestion. Swift reads the authorized
  // comparison runtime separately, and raw AI runs when explicitly requested.
  return jsonResponse({
    ...ingestion,
    ...(primaryTarget ? { primary_target: primaryTarget, analysis_mode: "raw_only" } : {}),
    processing: {
      ...ingestion.processing,
      status: "promoted",
      vnext_status: ingestion.processing.status,
    },
  }, 200)
})
