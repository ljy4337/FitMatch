import assert from "node:assert/strict"

const qaURL = "https://hnkplvyegonlhumlejst.supabase.co"
const actorID = "11111111-1111-4111-8111-111111111111"
const observationID = "22222222-2222-4222-8222-222222222222"
const productID = "33333333-3333-4333-8333-333333333333"
const payload = { external_product_id: "E492561", variants: [{ external_variant_id: "19" }] }

type Handler = (request: Request) => Promise<Response>
let handler: Handler | undefined
const serve = Object.getOwnPropertyDescriptor(Deno, "serve")!
Object.defineProperty(Deno, "serve", { value: (callback: Handler) => { handler = callback } })
try {
  await import("./index.ts")
} finally {
  Object.defineProperty(Deno, "serve", serve)
}
assert.ok(handler)

const providerInput = {
  retailer_facts: { structured_facts: { retailer_api: { product_name: "심리스다운재킷" } } },
  rows: [{
    id: "row-1", product_size_id: "size-1", parser_code: "uniqlo", raw_measurement_key: "chest",
    raw_label: "가슴단면", raw_value: 60, raw_unit_code: "cm", evidence_fingerprint: "fixture",
  }],
  vocabulary: [{
    measurement_code: "chest_width", representation_code: "FLAT_WIDTH", canonical_basis_code: "chest_pit_to_pit",
  }],
}

async function exercise(body: unknown, settings: {
  failedReservation?: boolean; mismatchedReceipt?: boolean; authorization?: boolean
} = {}) {
  const env = {
    SUPABASE_URL: qaURL, SUPABASE_ANON_KEY: "fake-anon",
    SUPABASE_SERVICE_ROLE_KEY: "fake-service", OPENAI_API_KEY: "fake-provider",
  }
  const preserved = Object.keys(env).map((key) => [key, Deno.env.get(key)] as const)
  for (const [key, value] of Object.entries(env)) Deno.env.set(key, value)

  const realFetch = globalThis.fetch
  const calls: string[] = []
  globalThis.fetch = async (input, init) => {
    const url = new URL(input instanceof Request ? input.url : String(input))
    calls.push(url.pathname)
    if (url.hostname === "api.openai.com" && url.pathname === "/v1/responses") {
      return Response.json({ error: { code: "rate_limit" } }, { status: 429 })
    }
    assert.equal(url.origin, qaURL)
    switch (url.pathname) {
      case "/auth/v1/user":
        return Response.json({ id: actorID, is_anonymous: false })
      case "/rest/v1/rpc/fitmatch_vnext_ingest_product_observation": {
        const input = JSON.parse(String(init?.body))
        assert.equal(input.p_actor_id, actorID)
        return Response.json({
          observation: { observation_id: observationID },
          processing: {
            observation_id: settings.mismatchedReceipt ? productID : observationID,
            product_id: productID,
            status: "PROCESSED",
          },
        })
      }
      case "/rest/v1/rpc/fitmatch_ai_raw_closet_observations":
        return Response.json([observationID])
      case "/rest/v1/rpc/fitmatch_ai_raw_reserve":
        return Response.json(settings.failedReservation ? { status: "failed" } : {
          status: "reserved", input: providerInput, analysis_id: observationID,
        })
      case "/rest/v1/fitmatch_ai_product_analyses":
        assert.equal(init?.method, "PATCH")
        assert.equal(JSON.parse(String(init?.body)).result.error, "provider_limit")
        return new Response(null, { status: 204 })
      case "/rest/v1/rpc/fitmatch_ai_primary_ingested_target": {
        const input = JSON.parse(String(init?.body))
        assert.equal(input.p_observation_id, observationID)
        assert.equal(input.p_source_variant_key, "19")
        return Response.json({ product_id: productID, source_variant_key: "19" })
      }
      default:
        assert.fail(`Unexpected request to ${url.pathname}`)
    }
  }
  try {
    const response = await handler!(new Request(`${qaURL}/functions/v1/product-observation`, {
      method: "POST",
      headers: settings.authorization === false ? {} : { Authorization: "Bearer fixture-user" },
      body: JSON.stringify(body),
    }))
    return { status: response.status, body: await response.json(), calls }
  } finally {
    globalThis.fetch = realFetch
    for (const [key, value] of preserved) {
      if (value === undefined) Deno.env.delete(key)
      else Deno.env.set(key, value)
    }
  }
}

for (const failedReservation of [false, true]) {
  Deno.test(`ordinary intake returns the exact receipt ${failedReservation ? "after an earlier AI failure" : "when AI is rate limited"}`, async () => {
    const result = await exercise({ payload }, { failedReservation })
    assert.equal(result.status, 200, JSON.stringify(result.body))
    assert.equal(result.body.observation.observation_id, observationID)
    assert.equal(result.body.processing.product_id, productID)
    assert.equal(result.body.processing.status, "promoted")
    assert.equal(result.body.processing.vnext_status, "PROCESSED")
    assert.deepEqual(result.calls, ["/auth/v1/user", "/rest/v1/rpc/fitmatch_vnext_ingest_product_observation"])
  })
}

Deno.test("explicit raw analysis still reports provider failure", async () => {
  const result = await exercise({ analyze_observation: observationID })
  assert.equal(result.status, 502)
  assert.equal(result.body.error, "provider_limit")
  assert.ok(result.calls.includes("/v1/responses"))
})

Deno.test("explicit primary comparison validates the exact target", async () => {
  const result = await exercise({ payload, mode: "ai_primary" })
  assert.equal(result.status, 200)
  assert.equal(result.body.analysis_mode, "raw_only")
  assert.equal(result.body.primary_target.source_variant_key, "19")
})

Deno.test("ordinary intake still rejects a mismatched receipt", async () => {
  const result = await exercise({ payload }, { mismatchedReceipt: true })
  assert.equal(result.status, 500)
  assert.equal(result.body.error, "invalid_ingestion_response")
})

Deno.test("unauthenticated intake never calls ingestion", async () => {
  const result = await exercise({ payload }, { authorization: false })
  assert.equal(result.status, 401)
  assert.deepEqual(result.calls, [])
})
